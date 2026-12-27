using System.Collections.Concurrent;
using System.IO.Compression;
using System.Text.Json;
using System.Text.RegularExpressions;
using NuGet.Frameworks;
using NuGet.Versioning;

internal sealed record Dependency(string Id, VersionRange Range);

internal sealed class PackageException(string message) : Exception(message);

// Packages downloaded from nuget.org, kept as <cache>/packages/<id>/<version>. Their contents are only ever read.
internal sealed partial class PackageStore(string cache)
{
    private const string Feed = "https://api.nuget.org/v3-flatcontainer";

    // The runtime packs hold the code behind .NET and ASP.NET Core. Any platform's copy reads the same;
    // nuget.org has no ASP.NET Core pack for iOS.
    private const string RuntimeIdentifier = "osx-arm64";

    // Far more than any package holds, and little enough to stop an archive made to fill the device.
    private const long MaxUnpackedBytes = 1L << 30;

    private readonly ConcurrentDictionary<string, Lazy<Task<Package>>> installs = new(StringComparer.OrdinalIgnoreCase);

    internal string Cache { get; } = cache;
    private string Root => Path.Combine(Cache, "packages");

    internal static Dependency Runtime(bool aspNet) => new(
        $"Microsoft.{(aspNet ? "AspNetCore" : "NETCore")}.App.Runtime.{RuntimeIdentifier}",
        VersionRange.Parse("10.0.*"));

    internal Package? Installed(Dependency dependency)
    {
        if (!ValidId().IsMatch(dependency.Id)) return null;
        var folder = Path.Combine(Root, dependency.Id.ToLowerInvariant());
        if (!Directory.Exists(folder)) return null;
        var versions = new List<NuGetVersion>();
        foreach (var path in Directory.EnumerateDirectories(folder))
            if (NuGetVersion.TryParse(Path.GetFileName(path), out var version)) versions.Add(version);
        var best = dependency.Range.FindBestMatch(versions);
        return best == null ? null : At(dependency.Id, best);
    }

    // Downloads the version NuGet would choose, unless it is already here.
    internal async Task<Package> Fetch(Dependency dependency)
    {
        var (id, range) = (dependency.Id, dependency.Range);
        if (!ValidId().IsMatch(id)) throw new PackageException("The project names an invalid package.");
        if (range is { HasLowerBound: true, IsMinInclusive: true, IsFloating: false } &&
            At(id, range.MinVersion!) is { } exact)
            return exact;

        NuGetVersion version;
        try
        {
            version = range.FindBestMatch(await Versions(id).ConfigureAwait(false)) ??
                throw new PackageException($"nuget.org has no version matching {range.PrettyPrint()}.");
        }
        catch (Exception error) when (Downloads.IsNetworkFailure(error))
        {
            return Installed(dependency) ?? throw new PackageException("nuget.org could not be reached.");
        }

        return At(id, version) ?? await installs.GetOrAdd($"{id}/{version}",
            _ => new Lazy<Task<Package>>(() => Install(id, version))).Value.ConfigureAwait(false);
    }

    // Follows dependencies from a project's direct references. A direct reference wins; otherwise the highest request does.
    // Each round starts again from the direct references with the versions chosen so far, so what only a replaced version
    // needed is left out, whichever of them came first.
    internal static async Task<(List<Package> Found, List<Dependency> Missing)> Resolve(
        IReadOnlyList<Dependency> direct, NuGetFramework framework, Func<Dependency, Task<Package?>> provide)
    {
        var pinned = direct.Select(dependency => dependency.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var answers = new Dictionary<Dependency, Package?>();
        var dependencies = new Dictionary<Package, List<Dependency>>();
        var rounds = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var chosen = new Dictionary<string, Package>(StringComparer.OrdinalIgnoreCase);
        while (true)
        {
            var requests = direct.ToList();
            var followed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            for (var index = 0; index < requests.Count; index++)
            {
                var id = requests[index].Id;
                if (!followed.Add(id) || !chosen.TryGetValue(id, out var package)) continue;
                if (!dependencies.TryGetValue(package, out var needed))
                    dependencies[package] = needed = package.Dependencies(framework)
                        .Where(dependency => !pinned.Contains(dependency.Id)).ToList();
                requests.AddRange(needed);
            }

            var unanswered = requests.Where(request => !answers.ContainsKey(request)).Distinct().ToList();
            var found = await Task.WhenAll(unanswered.Select(provide)).ConfigureAwait(false);
            foreach (var (request, package) in unanswered.Zip(found)) answers[request] = package;

            chosen = requests.Select(request => answers[request]).OfType<Package>()
                .GroupBy(package => package.Id, StringComparer.OrdinalIgnoreCase)
                .ToDictionary(versions => versions.Key, versions => versions.MaxBy(package => package.Version)!,
                    StringComparer.OrdinalIgnoreCase);
            // The same choice as in an earlier round is final. Versions that keep replacing each other end here too.
            if (!rounds.Add(string.Join(' ', chosen.Values.Select(package => $"{package.Id}/{package.Version}").Order())))
                return (chosen.Values.ToList(), requests.Where(request => answers[request] == null).Distinct().ToList());
        }
    }

    private Package? At(string id, NuGetVersion version)
    {
        var directory = Path.Combine(Root, id.ToLowerInvariant(), version.ToNormalizedString().ToLowerInvariant());
        return Directory.Exists(directory) ? new Package(id, version, directory) : null;
    }

    private static async Task<IEnumerable<NuGetVersion>> Versions(string id)
    {
        var data = await Downloads.GetAsync($"{Feed}/{id.ToLowerInvariant()}/index.json", TimeSpan.FromSeconds(30))
            .ConfigureAwait(false) ?? throw new PackageException("It isn't on nuget.org. Private packages aren't supported.");
        using var json = JsonDocument.Parse(data);
        return json.RootElement.GetProperty("versions").EnumerateArray()
            .Select(value => NuGetVersion.Parse(value.GetString()!)).ToArray();
    }

    private async Task<Package> Install(string id, NuGetVersion version)
    {
        var name = id.ToLowerInvariant();
        var number = version.ToNormalizedString().ToLowerInvariant();
        byte[] data;
        try
        {
            data = await Downloads.GetAsync($"{Feed}/{name}/{number}/{name}.{number}.nupkg", TimeSpan.FromMinutes(5))
                .ConfigureAwait(false) ?? throw new PackageException($"nuget.org has no version {number}.");
        }
        catch (Exception error) when (Downloads.IsNetworkFailure(error))
        {
            throw new PackageException("The download from nuget.org did not finish.");
        }

        var destination = Path.Combine(Root, name, number);
        var temporary = Path.Combine(Cache, "partial", Guid.NewGuid().ToString("N"));
        try
        {
            Extract(data, temporary);
            Directory.CreateDirectory(Path.GetDirectoryName(destination)!);
            try
            {
                Directory.Move(temporary, destination);
            }
            catch (IOException) when (Directory.Exists(destination))
            {
                // Another download of the same version finished first.
            }
        }
        finally
        {
            if (Directory.Exists(temporary)) Directory.Delete(temporary, recursive: true);
        }
        return new Package(id, version, destination);
    }

    private static void Extract(byte[] data, string directory)
    {
        Directory.CreateDirectory(directory);
        var prefix = Path.GetFullPath(directory) + Path.DirectorySeparatorChar;
        using var archive = new ZipArchive(new MemoryStream(data), ZipArchiveMode.Read);
        var entries = archive.Entries.Select(entry => (Entry: entry, Path: Uri.UnescapeDataString(entry.FullName)))
            .Where(item => Wanted(item.Path)).ToList();
        if (entries.Sum(item => item.Entry.Length) > MaxUnpackedBytes) throw new PackageException("It is too large to unpack.");
        var hasModern = entries.Any(item => Framework(item.Path) is { } framework && IsModern(framework));
        foreach (var (entry, path) in entries)
        {
            // Builds for older platforms take up room and are only needed when there is nothing newer.
            if (hasModern && Framework(path) is { } framework && !IsModern(framework)) continue;
            var target = Path.GetFullPath(Path.Combine(directory, path));
            if (!target.StartsWith(prefix, StringComparison.Ordinal)) continue;
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            entry.ExtractToFile(target, overwrite: true);
        }
    }

    private static string? Framework(string path)
    {
        var parts = path.Split('/');
        return parts.Length > 2 && parts[0].ToLowerInvariant() is "lib" or "ref" ? parts[1] : null;
    }

    private static bool IsModern(string folder)
    {
        var framework = NuGetFramework.ParseFolder(folder);
        return framework.Framework is ".NETStandard" ||
            framework.Framework is ".NETCoreApp" && !framework.HasPlatform;
    }

    // The manifest, assemblies and their symbols. Nothing for Windows, no translations, documentation or tools.
    private static bool Wanted(string path)
    {
        var parts = path.Split('/');
        if (parts.Length == 1) return path.EndsWith(".nuspec", StringComparison.OrdinalIgnoreCase);
        var folder = parts[0].ToLowerInvariant();
        if (folder == "runtimes" && (parts.Length < 4 || parts[1].StartsWith("win", StringComparison.OrdinalIgnoreCase)))
            return false;
        if (folder is not ("ref" or "lib" or "runtimes")) return false;
        if (path.EndsWith(".resources.dll", StringComparison.OrdinalIgnoreCase)) return false;
        var extension = Path.GetExtension(path).ToLowerInvariant();
        return extension is ".dll" or ".pdb" || parts[^1] == "_._";
    }

    [GeneratedRegex(@"^[A-Za-z0-9_](?:[A-Za-z0-9_.\-]{0,127})$")]
    private static partial Regex ValidId();
}
