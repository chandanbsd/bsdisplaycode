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
                    var link = token.IsKind(SyntaxKind.IdentifierToken) && token.Parent is SimpleNameSyntax;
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
        string? role = null;
        if (kind == SyntaxKind.IdentifierToken) role = IdentifierRole(token);
        else if (SyntaxFacts.IsKeywordKind(kind)) role = IsControlKeyword(token) ? "controlKeyword" : "keyword";
        else if (kind == SyntaxKind.NumericLiteralToken) role = "number";
        else if (IsString(kind)) role = "string";
        if (role is not null) WriteSpan(writer, start, token.Span.Length, role, link);
    }

    private static bool IsControlKeyword(SyntaxToken token) => token.Kind() switch
    {
        SyntaxKind.IfKeyword or SyntaxKind.ElseKeyword or SyntaxKind.SwitchKeyword or SyntaxKind.CaseKeyword or
        SyntaxKind.ForKeyword or SyntaxKind.ForEachKeyword or SyntaxKind.WhileKeyword or SyntaxKind.DoKeyword or
        SyntaxKind.BreakKeyword or SyntaxKind.ContinueKeyword or SyntaxKind.ReturnKeyword or SyntaxKind.GotoKeyword or
        SyntaxKind.ThrowKeyword or SyntaxKind.TryKeyword or SyntaxKind.CatchKeyword or SyntaxKind.FinallyKeyword or
        SyntaxKind.YieldKeyword or SyntaxKind.WhenKeyword => true,
        SyntaxKind.InKeyword => token.Parent is CommonForEachStatementSyntax,
        SyntaxKind.DefaultKeyword => token.Parent is DefaultSwitchLabelSyntax,
        _ => false
    };

    // Judged from where the name sits in this one file, without a semantic model.
    private static string IdentifierRole(SyntaxToken token) => token.Parent switch
    {
        BaseTypeDeclarationSyntax or DelegateDeclarationSyntax or TypeParameterSyntax or
        ConstructorDeclarationSyntax or DestructorDeclarationSyntax => "type",
        MethodDeclarationSyntax or LocalFunctionStatementSyntax => "method",
        SimpleNameSyntax name => NameRole(name),
        _ => "identifier"
    };

    private static string NameRole(SimpleNameSyntax name)
    {
        if (name is IdentifierNameSyntax { IsVar: true } ||
            name is IdentifierNameSyntax { Parent: TypeConstraintSyntax, Identifier.Text: "notnull" or "unmanaged" })
            return "keyword";
        if (name.Ancestors().Any(node => node is BaseNamespaceDeclarationSyntax space && space.Name.Span.Contains(name.Span) ||
                                         node is UsingDirectiveSyntax))
            return "text";

        var invoked = name.Parent switch
        {
            MemberAccessExpressionSyntax member when member.Name == name => member,
            MemberBindingExpressionSyntax binding => binding,
            _ => (ExpressionSyntax)name
        };
        if (invoked.Parent is InvocationExpressionSyntax call && call.Expression == invoked)
            return name.Identifier.ValueText == "nameof" && invoked == name ? "keyword" : "method";

        NameSyntax whole = name;
        while (whole.Parent is QualifiedNameSyntax outer && outer.Right == whole ||
               whole.Parent is AliasQualifiedNameSyntax alias && alias.Name == whole)
            whole = (NameSyntax)whole.Parent;
        if (whole.Parent is QualifiedNameSyntax qualified && qualified.Left == whole) return "text";
        if (whole.Parent is AttributeSyntax or TypeParameterConstraintClauseSyntax || SyntaxFacts.IsInTypeOnlyContext(whole))
            return "type";
        return "identifier";
    }

    private static void WriteSpan(Utf8JsonWriter writer, int offset, int length, string kind, bool link = false)
    {
        if (length == 0) return;
        writer.WriteStartObject();
        writer.WriteNumber("offset", offset);
        writer.WriteNumber("length", length);
        writer.WriteString("kind", kind);
        if (link) writer.WriteBoolean("link", true);
        writer.WriteEndObject();
    }
}
