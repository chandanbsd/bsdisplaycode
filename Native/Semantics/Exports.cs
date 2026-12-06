using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

internal static class Exports
{
    [UnmanagedCallersOnly(EntryPoint = "reader_highlight")]
    internal static nint Highlight(nint source)
    {
        try
        {
            var root = CSharpSyntaxTree.ParseText(Read(source)).GetRoot();
            return Json(writer =>
            {
                writer.WriteStartArray();
                foreach (var token in root.DescendantTokens())
                {
                    foreach (var trivia in token.LeadingTrivia) WriteTrivia(writer, trivia);
                    var kind = token.Kind();
                    var link = kind == SyntaxKind.IdentifierToken && token.Parent is SimpleNameSyntax;
                    WriteToken(writer, token, token.SpanStart, link);
                    foreach (var trivia in token.TrailingTrivia) WriteTrivia(writer, trivia);
                }
                writer.WriteEndArray();
            });
        }
        catch (Exception)
        {
            return Marshal.StringToCoTaskMemUTF8("[]");
        }
    }

    [UnmanagedCallersOnly(EntryPoint = "reader_resolve")]
    internal static nint Resolve(nint root, nint file, nint framework, int offset)
    {
        try
        {
            var workspace = new SourceWorkspace(Read(root), Read(framework));
            var result = workspace.FindDefinition(Read(file), offset);
            return Json(writer =>
            {
                writer.WriteStartObject();
                if (result is { } definition)
                {
                    writer.WriteString("path", definition.Path);
                    writer.WriteNumber("offset", definition.Offset);
                }
                writer.WriteEndObject();
            });
        }
        catch (InvalidDataException error)
        {
            return Message(error.Message);
        }
        catch (Exception)
        {
            return Message("The project's source or reference information could not be read.");
        }
    }

    [UnmanagedCallersOnly(EntryPoint = "reader_free")]
    internal static void Free(nint buffer) => Marshal.FreeCoTaskMem(buffer);

    private static string Read(nint value) => Marshal.PtrToStringUTF8(value) ?? "";

    private static nint Message(string message) => Json(writer =>
    {
        writer.WriteStartObject();
        writer.WriteString("message", message);
        writer.WriteEndObject();
    });

    private static nint Json(Action<Utf8JsonWriter> write)
    {
        using var stream = new MemoryStream();
        using (var writer = new Utf8JsonWriter(stream)) write(writer);
        return Marshal.StringToCoTaskMemUTF8(Encoding.UTF8.GetString(stream.ToArray()));
    }

    private static void WriteTrivia(Utf8JsonWriter writer, SyntaxTrivia trivia)
    {
        if (trivia.IsKind(SyntaxKind.SingleLineCommentTrivia) ||
            trivia.IsKind(SyntaxKind.MultiLineCommentTrivia) ||
            trivia.IsKind(SyntaxKind.SingleLineDocumentationCommentTrivia) ||
            trivia.IsKind(SyntaxKind.MultiLineDocumentationCommentTrivia))
            WriteSpan(writer, trivia.SpanStart, trivia.Span.Length, "comment");
        else if (trivia.IsKind(SyntaxKind.DisabledTextTrivia))
        {
            foreach (var token in SyntaxFactory.ParseTokens(trivia.ToString()))
                WriteToken(writer, token, trivia.SpanStart + token.SpanStart, token.IsKind(SyntaxKind.IdentifierToken));
        }
        else if (trivia.IsDirective)
            WriteSpan(writer, trivia.SpanStart, trivia.Span.Length, "directive");
    }

    private static bool IsString(SyntaxKind kind) => kind is
        SyntaxKind.StringLiteralToken or SyntaxKind.CharacterLiteralToken or SyntaxKind.Utf8StringLiteralToken or
        SyntaxKind.SingleLineRawStringLiteralToken or SyntaxKind.MultiLineRawStringLiteralToken or
        SyntaxKind.Utf8SingleLineRawStringLiteralToken or SyntaxKind.Utf8MultiLineRawStringLiteralToken or
        SyntaxKind.InterpolatedStringStartToken or SyntaxKind.InterpolatedVerbatimStringStartToken or
        SyntaxKind.InterpolatedSingleLineRawStringStartToken or SyntaxKind.InterpolatedMultiLineRawStringStartToken or
        SyntaxKind.InterpolatedStringTextToken or SyntaxKind.InterpolatedStringEndToken or
        SyntaxKind.InterpolatedRawStringEndToken;

    private static void WriteToken(Utf8JsonWriter writer, SyntaxToken token, int start, bool link)
    {
        var kind = token.Kind();
        if (link) WriteSpan(writer, start, token.Span.Length, "identifier");
        else if (SyntaxFacts.IsKeywordKind(kind)) WriteSpan(writer, start, token.Span.Length, "keyword");
        else if (kind == SyntaxKind.NumericLiteralToken) WriteSpan(writer, start, token.Span.Length, "number");
        else if (IsString(kind)) WriteSpan(writer, start, token.Span.Length, "string");
    }

    private static void WriteSpan(Utf8JsonWriter writer, int offset, int length, string kind)
    {
        if (length == 0) return;
        writer.WriteStartObject();
        writer.WriteNumber("offset", offset);
        writer.WriteNumber("length", length);
        writer.WriteString("kind", kind);
        writer.WriteEndObject();
    }
}
