using System.Text.Json;

// Beside each external file, which assemblies its code came with, so references inside it can be followed too.
// Paths are kept relative to the cache or the workspace: iPadOS moves the app's container when the app is updated.
internal sealed record SourceNote(ExternalDocument Document, IReadOnlyList<string> Assemblies)
{
    internal static string Path(string file) => file + ".json";

    internal byte[] Write(string cache, string root)
    {
        using var stream = new MemoryStream();
        using (var writer = new Utf8JsonWriter(stream))
        {
            writer.WriteStartObject();
            Document.WriteProperties(writer);
            WritePaths("assemblies", cache, path => path.StartsWith(cache + System.IO.Path.DirectorySeparatorChar, StringComparison.Ordinal));
            WritePaths("workspace", root, path => WorkspaceFiles.Contains(root, path));
            writer.WriteEndObject();

            void WritePaths(string name, string folder, Func<string, bool> isInside)
            {
                writer.WriteStartArray(name);
                foreach (var path in Assemblies.Where(isInside))
                    writer.WriteStringValue(System.IO.Path.GetRelativePath(folder, path));
                writer.WriteEndArray();
            }
        }
        return stream.ToArray();
    }

    internal static SourceNote? Read(string file, string cache, string root)
    {
        if (!File.Exists(Path(file))) return null;
        using var json = JsonDocument.Parse(File.ReadAllBytes(Path(file)));
        return new SourceNote(ExternalDocument.Read(json.RootElement), [
            .. Paths("assemblies", cache).Where(File.Exists),
            .. Paths("workspace", root).Where(path => WorkspaceFiles.Contains(root, path))
        ]);

        IEnumerable<string> Paths(string name, string folder) =>
            json.RootElement.GetProperty(name).EnumerateArray()
                .Select(value => System.IO.Path.Combine(folder, value.GetString()!));
    }
}
