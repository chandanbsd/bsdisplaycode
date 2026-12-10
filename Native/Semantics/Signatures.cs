using System.Text;
using Microsoft.CodeAnalysis;

// The last resort when there is no source and nothing to decompile: a type's declarations.
internal static class Signatures
{
    private static readonly SymbolDisplayFormat Member = new(
        genericsOptions: SymbolDisplayGenericsOptions.IncludeTypeParameters,
        memberOptions: SymbolDisplayMemberOptions.IncludeAccessibility | SymbolDisplayMemberOptions.IncludeModifiers |
            SymbolDisplayMemberOptions.IncludeType | SymbolDisplayMemberOptions.IncludeParameters |
            SymbolDisplayMemberOptions.IncludeRef,
        parameterOptions: SymbolDisplayParameterOptions.IncludeType | SymbolDisplayParameterOptions.IncludeName |
            SymbolDisplayParameterOptions.IncludeParamsRefOut | SymbolDisplayParameterOptions.IncludeDefaultValue |
            SymbolDisplayParameterOptions.IncludeExtensionThis,
        propertyStyle: SymbolDisplayPropertyStyle.ShowReadWriteDescriptor,
        delegateStyle: SymbolDisplayDelegateStyle.NameAndSignature,
        kindOptions: SymbolDisplayKindOptions.IncludeMemberKeyword,
        miscellaneousOptions: SymbolDisplayMiscellaneousOptions.UseSpecialTypes);

    internal static string Write(INamedTypeSymbol type)
    {
        var text = new StringBuilder();
        var namespaces = new SortedSet<string>(StringComparer.Ordinal);
        Collect(type, namespaces);
        var own = type.ContainingNamespace is { IsGlobalNamespace: false } space ? space.ToDisplayString() : "";
        namespaces.Remove(own);
        foreach (var name in namespaces) text.Append("using ").Append(name).Append(";\n");
        if (namespaces.Count > 0) text.Append('\n');
        if (own.Length > 0) text.Append("namespace ").Append(own).Append(";\n\n");
        Add(text, type, "");
        return text.ToString();
    }

    // Names are written short, so the file says which namespaces they come from.
    private static void Collect(INamedTypeSymbol type, ISet<string> namespaces)
    {
        void Use(ITypeSymbol? used)
        {
            if (used is IArrayTypeSymbol array) Use(array.ElementType);
            if (used is not INamedTypeSymbol named) return;
            if (named.SpecialType == SpecialType.None && named.ContainingNamespace is { IsGlobalNamespace: false } space)
                namespaces.Add(space.ToDisplayString());
            foreach (var argument in named.TypeArguments) Use(argument);
        }

        Use(type.BaseType);
        foreach (var item in type.Interfaces) Use(item);
        foreach (var member in type.GetMembers().Where(Visible))
        {
            if (member is IMethodSymbol method)
            {
                Use(method.ReturnType);
                foreach (var parameter in method.Parameters) Use(parameter.Type);
            }
            else if (member is IPropertySymbol property) Use(property.Type);
            else if (member is IFieldSymbol field) Use(field.Type);
            else if (member is IEventSymbol happening) Use(happening.Type);
            else if (member is INamedTypeSymbol nested) Collect(nested, namespaces);
        }
    }

    private static bool Visible(ISymbol member) => !member.IsImplicitlyDeclared && member.DeclaredAccessibility is
        Accessibility.Public or Accessibility.Protected or Accessibility.ProtectedOrInternal;

    private static void Add(StringBuilder text, INamedTypeSymbol type, string indent)
    {
        var name = type.ToDisplayString(SymbolDisplayFormat.MinimallyQualifiedFormat);
        if (type.ContainingType != null) name = name[(name.LastIndexOf('.') + 1)..];
        if (type.TypeKind == TypeKind.Delegate)
        {
            var invoke = type.DelegateInvokeMethod!;
            text.Append(indent).Append("public delegate ")
                .Append(invoke.ReturnType.ToDisplayString(SymbolDisplayFormat.MinimallyQualifiedFormat))
                .Append(' ').Append(name).Append('(')
                .Append(string.Join(", ", invoke.Parameters.Select(parameter => parameter.ToDisplayString(Member))))
                .Append(");\n");
            return;
        }

        var kind = type.TypeKind switch
        {
            TypeKind.Interface => "interface",
            TypeKind.Enum => "enum",
            TypeKind.Struct => type.IsRecord ? "record struct" : "struct",
            _ => type.IsRecord ? "record" : "class"
        };
        var modifier = type.IsStatic ? "static " : type.TypeKind == TypeKind.Class && type.IsAbstract ? "abstract "
            : type.TypeKind == TypeKind.Class && type.IsSealed ? "sealed " : "";
        var bases = new List<ITypeSymbol>();
        if (type.TypeKind == TypeKind.Class && type.BaseType is { SpecialType: not SpecialType.System_Object } parent)
            bases.Add(parent);
        if (type.TypeKind != TypeKind.Enum) bases.AddRange(type.Interfaces);

        text.Append(indent).Append("public ").Append(modifier).Append(kind).Append(' ').Append(name);
        if (bases.Count > 0)
            text.Append(" : ").Append(string.Join(", ",
                bases.Select(item => item.ToDisplayString(SymbolDisplayFormat.MinimallyQualifiedFormat))));
        text.Append('\n').Append(indent).Append("{\n");

        var inner = indent + "    ";
        foreach (var member in type.GetMembers().Where(Visible))
        {
            if (member is IMethodSymbol { AssociatedSymbol: not null }) continue;
            if (member is INamedTypeSymbol nested) Add(text, nested, inner);
            else if (type.TypeKind == TypeKind.Enum) text.Append(inner).Append(member.Name).Append(",\n");
            else text.Append(inner).Append(member.ToDisplayString(Member).TrimEnd(';'))
                .Append(member is IPropertySymbol ? "\n" : ";\n");
        }
        text.Append(indent).Append("}\n");
    }
}
