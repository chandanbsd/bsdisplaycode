using System.Text.Json;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

// Colors C# source from its syntax alone, and marks the names that can be followed. The roles are the ones the app
// has a color for.
internal static class Highlighter
{
    internal static void Write(Utf8JsonWriter writer, string source)
    {
        writer.WriteStartArray();
        foreach (var token in CSharpSyntaxTree.ParseText(source).GetRoot().DescendantTokens())
        {
            foreach (var trivia in token.LeadingTrivia) WriteTrivia(writer, trivia);
            var isLink = token.IsKind(SyntaxKind.IdentifierToken) && token.Parent is SimpleNameSyntax;
            WriteToken(writer, token, token.SpanStart, isLink);
            foreach (var trivia in token.TrailingTrivia) WriteTrivia(writer, trivia);
        }
        writer.WriteEndArray();
    }

    private static void WriteTrivia(Utf8JsonWriter writer, SyntaxTrivia trivia)
    {
        if (trivia.IsKind(SyntaxKind.SingleLineCommentTrivia) ||
            trivia.IsKind(SyntaxKind.MultiLineCommentTrivia) ||
            trivia.IsKind(SyntaxKind.SingleLineDocumentationCommentTrivia) ||
            trivia.IsKind(SyntaxKind.MultiLineDocumentationCommentTrivia))
            // The plain span of a documentation comment leaves out its first `///`.
            WriteSpan(writer, trivia.FullSpan.Start, trivia.FullSpan.Length, "comment");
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

    private static void WriteToken(Utf8JsonWriter writer, SyntaxToken token, int start, bool isLink)
    {
        var kind = token.Kind();
        string? role = null;
        if (kind == SyntaxKind.IdentifierToken) role = IdentifierRole(token);
        else if (SyntaxFacts.IsKeywordKind(kind)) role = IsControlKeyword(token) ? "controlKeyword" : "keyword";
        else if (kind == SyntaxKind.NumericLiteralToken) role = "number";
        else if (IsString(kind)) role = "string";
        if (role is not null) WriteSpan(writer, start, token.Span.Length, role, isLink);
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

    private static void WriteSpan(Utf8JsonWriter writer, int offset, int length, string role, bool isLink = false)
    {
        if (length == 0) return;
        writer.WriteStartObject();
        writer.WriteNumber("offset", offset);
        writer.WriteNumber("length", length);
        writer.WriteString("role", role);
        if (isLink) writer.WriteBoolean("isLink", true);
        writer.WriteEndObject();
    }
}
