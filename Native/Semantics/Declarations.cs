using System.Text.RegularExpressions;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

// Finds where a symbol is declared in the text of an external file.
internal static partial class Declarations
{
    // The offset of the symbol's name, or null when this text does not declare it.
    internal static int? Find(string text, ISymbol symbol)
    {
        var root = CSharpSyntaxTree.ParseText(text, ExternalSource.ParseOptions).GetRoot();
        if (symbol is INamedTypeSymbol type)
            return Types(root, type).Select(node => (int?)Name(node).SpanStart).FirstOrDefault();
        if (symbol.ContainingType == null) return null;

        var parameters = symbol switch
        {
            IMethodSymbol method => method.Parameters,
            IPropertySymbol property => property.Parameters,
            _ => []
        };
        return Types(root, symbol.ContainingType)
            .SelectMany(node => node switch
            {
                TypeDeclarationSyntax declaration => declaration.Members,
                EnumDeclarationSyntax declaration => declaration.Members,
                _ => Enumerable.Empty<MemberDeclarationSyntax>()
            })
            .SelectMany(member => Names(member, symbol))
            .Where(candidate => CanTake(candidate.Parameters, parameters))
            .OrderByDescending(candidate => Likeness(candidate.Parameters, parameters))
            .Select(candidate => (int?)candidate.Name.SpanStart)
            .FirstOrDefault();
    }

    private static IEnumerable<MemberDeclarationSyntax> Types(SyntaxNode root, INamedTypeSymbol type)
    {
        var name = ExternalSource.MetadataName(type);
        return root.DescendantNodes().OfType<MemberDeclarationSyntax>().Where(node =>
            node is BaseTypeDeclarationSyntax or DelegateDeclarationSyntax && MetadataName(node) == name);
    }

    // The name an assembly gives to a type, such as System.Collections.Generic.List`1+Enumerator.
    private static string MetadataName(MemberDeclarationSyntax node)
    {
        var arity = node switch
        {
            TypeDeclarationSyntax declaration => declaration.Arity,
            DelegateDeclarationSyntax declaration => declaration.Arity,
            _ => 0
        };
        var name = Name(node).ValueText + (arity == 0 ? "" : $"`{arity}");
        return node.Parent is TypeDeclarationSyntax outer
            ? $"{MetadataName(outer)}+{name}"
            : string.Join('.', node.Ancestors().OfType<BaseNamespaceDeclarationSyntax>().Reverse()
                .Select(space => space.Name.ToString()).Append(name));
    }

    private static SyntaxToken Name(MemberDeclarationSyntax node) => node switch
    {
        BaseTypeDeclarationSyntax declaration => declaration.Identifier,
        DelegateDeclarationSyntax declaration => declaration.Identifier,
        _ => node.GetFirstToken()
    };

    private static IEnumerable<(SyntaxToken Name, BaseParameterListSyntax? Parameters)> Names(
        MemberDeclarationSyntax member, ISymbol symbol)
    {
        switch (member)
        {
            case MethodDeclarationSyntax method when symbol is IMethodSymbol target &&
                method.Identifier.ValueText == target.Name && method.Arity == target.Arity:
                yield return (method.Identifier, method.ParameterList);
                break;
            case ConstructorDeclarationSyntax constructor
                when symbol is IMethodSymbol { MethodKind: MethodKind.Constructor }:
                yield return (constructor.Identifier, constructor.ParameterList);
                break;
            case OperatorDeclarationSyntax operation when symbol is IMethodSymbol { MethodKind: MethodKind.UserDefinedOperator }:
                yield return (operation.OperatorToken, operation.ParameterList);
                break;
            case PropertyDeclarationSyntax property when symbol is IPropertySymbol && property.Identifier.ValueText == symbol.Name:
                yield return (property.Identifier, null);
                break;
            case IndexerDeclarationSyntax indexer when symbol is IPropertySymbol { IsIndexer: true }:
                yield return (indexer.ThisKeyword, indexer.ParameterList);
                break;
            case EventDeclarationSyntax happening when symbol is IEventSymbol && happening.Identifier.ValueText == symbol.Name:
                yield return (happening.Identifier, null);
                break;
            case BaseFieldDeclarationSyntax field when symbol is IFieldSymbol or IEventSymbol:
                foreach (var variable in field.Declaration.Variables)
                    if (variable.Identifier.ValueText == symbol.Name)
                        yield return (variable.Identifier, null);
                break;
            case EnumMemberDeclarationSyntax value when value.Identifier.ValueText == symbol.Name:
                yield return (value.Identifier, null);
                break;
        }
    }

    // Overloads differ in how many parameters they take, in which of them are passed by reference, or in their types.
    private static bool CanTake(BaseParameterListSyntax? written, IReadOnlyList<IParameterSymbol> wanted)
    {
        var parameters = written?.Parameters ?? default;
        return parameters.Count == wanted.Count && parameters.Zip(wanted).All(pair =>
            pair.First.Modifiers.Any(modifier => modifier.Kind() is
                SyntaxKind.RefKeyword or SyntaxKind.OutKeyword or SyntaxKind.InKeyword) == (pair.Second.RefKind != RefKind.None));
    }

    private static int Likeness(BaseParameterListSyntax? written, IReadOnlyList<IParameterSymbol> wanted) =>
        (written?.Parameters ?? default).Zip(wanted)
            .Sum(pair => TypeNames.Max(format =>
                Likeness(pair.First.Type?.ToString() ?? "", pair.Second.Type.ToDisplayString(format))));

    // Older code writes String where newer code writes string.
    private static readonly SymbolDisplayFormat[] TypeNames =
    [
        SymbolDisplayFormat.FullyQualifiedFormat,
        SymbolDisplayFormat.FullyQualifiedFormat.RemoveMiscellaneousOptions(SymbolDisplayMiscellaneousOptions.UseSpecialTypes)
    ];

    // A type is written with as much of its namespace as the file needs. The more of it agrees, the surer the match.
    // A question mark decides only between types that are otherwise the same, as an assembly does not always have it.
    private static int Likeness(string written, string full)
    {
        var (source, symbol) = (Plain(written), Plain(full));
        var names = source == symbol ? 3 : symbol.EndsWith($".{source}", StringComparison.Ordinal) ? 2
            : Qualifier().Replace(source, "") == Qualifier().Replace(symbol, "") ? 1 : 0;
        return 2 * names + (written.EndsWith('?') == full.EndsWith('?') ? 1 : 0);
    }

    private static string Plain(string type) => type.Replace("global::", "").Replace(" ", "").Replace("?", "");

    [GeneratedRegex(@"[\w.]+\.")]
    private static partial Regex Qualifier();
}
