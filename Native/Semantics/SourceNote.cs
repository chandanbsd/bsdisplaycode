using System.Text.Json;

// Beside each external file, which assemblies its code came with, so references inside it can be followed too.
// Paths are kept relative to the cache: iPadOS moves the app's container when the app is updated.
internal sealed record SourceNote(ExternalDocument Document, IReadOnlyList<string> Assemblies)
{
    internal static void Save(string file, ExternalDocument document, IEnumerable<string> assemblies, string cache)
    {
        using var stream = new MemoryStream();
        using (var writer = new Utf8JsonWriter(stream))
        {
            writer.WriteStartObject();
            document.WriteProperties(writer);
            writer.WriteStartArray("assemblies");
            foreach (var path in assemblies)
                if (path.StartsWith(cache + Path.DirectorySeparatorChar, StringComparison.Ordinal))
                    writer.WriteStringValue(Path.GetRelativePath(cache, path));
            writer.WriteEndArray();
            writer.WriteEndObject();
        }
        Downloads.Save(file + ".json", stream.ToArray());
    }

    internal static SourceNote? Read(string file, string cache)
    {
        if (!File.Exists(file + ".json")) return null;
        using var json = JsonDocument.Parse(File.ReadAllBytes(file + ".json"));
        var root = json.RootElement;
        return new SourceNote(
            ExternalDocument.Read(root),
            root.GetProperty("assemblies").EnumerateArray()
                .Select(value => Path.Combine(cache, value.GetString()!)).Where(File.Exists).ToList());
    }
}
