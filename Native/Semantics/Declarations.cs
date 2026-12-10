using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

// Finds where a symbol is declared in the text of an external file.
internal static class Declarations
{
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
            .OfType<TypeDeclarationSyntax>().SelectMany(node => node.Members)
            .Concat(Types(root, symbol.ContainingType).OfType<EnumDeclarationSyntax>().SelectMany(node => node.Members))
            .SelectMany(member => Names(member, symbol))
            .OrderByDescending(candidate => Score(candidate.Parameters, parameters))
            .Select(candidate => (int?)candidate.Name.SpanStart)
            .FirstOrDefault();
    }

    private static IEnumerable<MemberDeclarationSyntax> Types(SyntaxNode root, INamedTypeSymbol type) =>
        root.DescendantNodes().OfType<MemberDeclarationSyntax>().Where(node => node switch
        {
            TypeDeclarationSyntax declaration => declaration.Identifier.ValueText == type.Name &&
                (declaration.TypeParameterList?.Parameters.Count ?? 0) == type.Arity,
            EnumDeclarationSyntax declaration => declaration.Identifier.ValueText == type.Name,
            DelegateDeclarationSyntax declaration => declaration.Identifier.ValueText == type.Name &&
                (declaration.TypeParameterList?.Parameters.Count ?? 0) == type.Arity,
            _ => false
        });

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
            case MethodDeclarationSyntax method when symbol is IMethodSymbol && method.Identifier.ValueText == symbol.Name:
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

    // Overloads are told apart by how many parameters they take and how their types are written.
    private static int Score(BaseParameterListSyntax? written, IReadOnlyList<IParameterSymbol> wanted)
    {
        var parameters = written?.Parameters ?? default;
        if (parameters.Count != wanted.Count) return -Math.Abs(parameters.Count - wanted.Count) - 100;
        return parameters.Zip(wanted).Count(pair => Simple(pair.First.Type?.ToString() ?? "") ==
            Simple(pair.Second.Type.ToDisplayString(SymbolDisplayFormat.MinimallyQualifiedFormat)));
    }

    private static string Simple(string type)
    {
        var generic = type.IndexOf('<');
        var head = generic < 0 ? type : type[..generic];
        return type[(head.LastIndexOf('.') + 1)..].Replace(" ", "").TrimEnd('?');
    }
}
