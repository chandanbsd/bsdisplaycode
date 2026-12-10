using System.Collections.Concurrent;
using System.IO.Compression;
using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Xml.Linq;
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
    internal static async Task<List<Package>> Resolve(
        IReadOnlyList<Dependency> direct, NuGetFramework framework, Func<Dependency, Task<Package?>> provide)
    {
        var chosen = new Dictionary<string, Package>(StringComparer.OrdinalIgnoreCase);
        var pinned = direct.Select(dependency => dependency.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
        var pending = direct.ToList();
        while (pending.Count > 0)
        {
            var found = await Task.WhenAll(pending.Select(provide)).ConfigureAwait(false);
            pending = [];
            foreach (var package in found.OfType<Package>())
            {
                if (chosen.TryGetValue(package.Id, out var existing) && existing.Version >= package.Version) continue;
                chosen[package.Id] = package;
                pending.AddRange(package.Dependencies(framework).Where(dependency => !pinned.Contains(dependency.Id)));
            }
        }
        return chosen.Values.ToList();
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

internal sealed record Package(string Id, NuGetVersion Version, string Directory)
{
    internal bool IsRuntime => Id.Contains(".App.Runtime.", StringComparison.OrdinalIgnoreCase);

    // What a project compiles against.
    internal IEnumerable<string> ReferenceAssemblies(NuGetFramework framework) =>
        Nearest("ref", framework) ?? Nearest("lib", framework) ?? [];

    // What holds the method bodies.
    internal IEnumerable<string> ImplementationAssemblies(NuGetFramework framework)
    {
        if (IsRuntime)
        {
            var runtimes = Path.Combine(Directory, "runtimes");
            return System.IO.Directory.Exists(runtimes)
                ? System.IO.Directory.EnumerateFiles(runtimes, "*.dll", SearchOption.AllDirectories)
                    .Where(Assemblies.IsManaged)
                : [];
        }
        foreach (var platform in new[] { "ios", "osx", "unix" })
            if (Nearest(Path.Combine("runtimes", platform, "lib"), framework) is { } specific)
                return specific;
        return Nearest("lib", framework) ?? Nearest("ref", framework) ?? [];
    }

    internal IEnumerable<Dependency> Dependencies(NuGetFramework framework)
    {
        var dependencies = Metadata()?.Elements().FirstOrDefault(element => element.Name.LocalName == "dependencies");
        if (dependencies == null) return [];
        var groups = dependencies.Elements().Where(element => element.Name.LocalName == "group").ToList();
        var entries = groups.Count == 0 ? dependencies.Elements() : Group(groups, framework)?.Elements() ?? [];
        return entries.Where(element => element.Name.LocalName == "dependency" && element.Attribute("id") != null)
            .Select(element => new Dependency((string)element.Attribute("id")!,
                VersionRange.TryParse((string?)element.Attribute("version") ?? "", out var range) ? range : VersionRange.All))
            .ToList();
    }

    internal bool UsesAspNet(NuGetFramework framework)
    {
        var references = Metadata()?.Elements().FirstOrDefault(element => element.Name.LocalName == "frameworkReferences");
        var groups = references?.Elements().ToList();
        return groups != null && Group(groups, framework)?.Elements()
            .Any(element => (string?)element.Attribute("name") == "Microsoft.AspNetCore.App") == true;
    }

    private XElement? Metadata()
    {
        var manifest = System.IO.Directory.EnumerateFiles(Directory, "*.nuspec").FirstOrDefault();
        return manifest == null ? null
            : XDocument.Load(manifest).Root?.Elements().FirstOrDefault(element => element.Name.LocalName == "metadata");
    }

    private static XElement? Group(List<XElement> groups, NuGetFramework framework)
    {
        var byFramework = new Dictionary<NuGetFramework, XElement>();
        foreach (var group in groups)
        {
            var name = (string?)group.Attribute("targetFramework");
            byFramework[name == null ? NuGetFramework.AnyFramework : NuGetFramework.Parse(name)] = group;
        }
        var nearest = new FrameworkReducer().GetNearest(framework, byFramework.Keys);
        return nearest != null ? byFramework[nearest] : byFramework.GetValueOrDefault(NuGetFramework.AnyFramework);
    }

    private IEnumerable<string>? Nearest(string kind, NuGetFramework framework)
    {
        var parent = Path.Combine(Directory, kind);
        if (!System.IO.Directory.Exists(parent)) return null;
        var byFramework = new Dictionary<NuGetFramework, string>();
        foreach (var folder in System.IO.Directory.EnumerateDirectories(parent))
            byFramework[NuGetFramework.ParseFolder(Path.GetFileName(folder))] = folder;
        var nearest = new FrameworkReducer().GetNearest(framework, byFramework.Keys);
        if (nearest != null) return System.IO.Directory.EnumerateFiles(byFramework[nearest], "*.dll");
        // Old packages put assemblies directly in lib.
        var loose = System.IO.Directory.EnumerateFiles(parent, "*.dll").ToList();
        return loose.Count > 0 ? loose : null;
    }
}

internal static class Assemblies
{
    internal static bool IsManaged(string path) => Version(path) != null;

    internal static Version? Version(string path)
    {
        try
        {
            using var reader = new PEReader(File.OpenRead(path));
            if (!reader.HasMetadata) return null;
            var metadata = reader.GetMetadataReader();
            return metadata.IsAssembly ? metadata.GetAssemblyDefinition().Version : null;
        }
        catch (BadImageFormatException)
        {
            return null;
        }
    }

    // One file per assembly name. Where two sources have the same assembly, the newer one wins.
    internal static List<string> Unify(IEnumerable<string> paths)
    {
        var chosen = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var path in paths)
        {
            var name = Path.GetFileName(path);
            if (!chosen.TryGetValue(name, out var existing) || Version(path) > Version(existing))
                chosen[name] = path;
        }
        return chosen.Values.ToList();
    }
}
