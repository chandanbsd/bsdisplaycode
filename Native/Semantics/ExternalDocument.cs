using System.Text.Json;

// How external code was obtained. The names are the ones the app reads.
internal static class DocumentKind
{
    internal const string Original = "original";
    internal const string Decompiled = "decompiled";
    internal const string Signatures = "signatures";
}

// Why signatures are shown where decompiled code might have been.
internal static class Withheld
{
    // The package declares no open-source license.
    internal const string License = "license";
    // The author marked the assembly.
    internal const string Marked = "marked";
    // The person does not allow it.
    internal const string Declined = "declined";
}

// What the app shows above external code.
internal sealed record ExternalDocument(string Kind, string Assembly, string Version, string? Reason = null)
{
    internal void WriteProperties(Utf8JsonWriter writer)
    {
        writer.WriteString("kind", Kind);
        writer.WriteString("assembly", Assembly);
        writer.WriteString("version", Version);
        if (Reason != null) writer.WriteString("reason", Reason);
    }

    internal static ExternalDocument Read(JsonElement json) => new(
        json.GetProperty("kind").GetString()!, json.GetProperty("assembly").GetString()!,
        json.GetProperty("version").GetString()!,
        json.TryGetProperty("reason", out var reason) ? reason.GetString() : null);
}
