using System.Collections.Immutable;

// A temporary folder of source files, and the package cache beside it.
public sealed class TestWorkspace : IDisposable
{
    private readonly string folder = Directory.CreateTempSubdirectory("reader-").FullName;

    internal string Root => Path.Combine(folder, "workspace");
    internal PackageStore Store => new(Path.Combine(folder, "cache"));

    // The running .NET stands in for the reference assemblies the app carries.
    internal static readonly FrameworkReferences References = new(
        [.. ((string)AppContext.GetData("TRUSTED_PLATFORM_ASSEMBLIES")!).Split(Path.PathSeparator)
            .Where(path => Path.GetDirectoryName(path) == Path.GetDirectoryName(typeof(object).Assembly.Location))],
        ImmutableArray<string>.Empty);

    internal TestWorkspace(params (string Path, string Text)[] files)
    {
        Directory.CreateDirectory(Root);
        foreach (var (path, text) in files) Write(path, text);
    }

    internal string Write(string path, string text)
    {
        var full = Path.Combine(Root, path);
        Directory.CreateDirectory(Path.GetDirectoryName(full)!);
        File.WriteAllText(full, text);
        return full;
    }

    // Writes into the package cache, as if a package had been downloaded.
    internal string Cache(string path, string text)
    {
        var full = Path.Combine(Store.Cache, path);
        Directory.CreateDirectory(Path.GetDirectoryName(full)!);
        File.WriteAllText(full, text);
        return full;
    }

    // Follows the first use of `name` after `marker` in a file.
    internal Definition? Follow(string path, string marker, string name, Decompiling decompiling = Decompiling.Never)
    {
        var full = Path.Combine(Root, path);
        var text = File.ReadAllText(full);
        var offset = text.IndexOf(name, text.IndexOf(marker, StringComparison.Ordinal), StringComparison.Ordinal);
        return new SourceWorkspace(Root, References, Store).FindDefinition(full, offset, decompiling);
    }

    internal int LineOf(Definition definition) =>
        File.ReadAllText(Path.Combine(Root, definition.Path))[..definition.Offset].Count(character => character == '\n') + 1;

    public void Dispose() => Directory.Delete(folder, recursive: true);
}
