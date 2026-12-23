using System.Reflection.Metadata;
using System.Reflection.PortableExecutable;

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
