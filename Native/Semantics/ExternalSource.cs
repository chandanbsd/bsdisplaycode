using System.Security.Cryptography;
using System.Text;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

// Code from outside the workspace, written to a file the reader can show.
internal static class ExternalSource
{
    internal static readonly CSharpParseOptions ParseOptions = CSharpParseOptions.Default
        .WithLanguageVersion(LanguageVersion.Preview)
        .WithPreprocessorSymbols(new[] { "NET", "NETCOREAPP", "NET10_0" }
            .Concat(Enumerable.Range(5, 6).Select(version => $"NET{version}_0_OR_GREATER")));

    private static string Folder(PackageStore store) => Path.Combine(store.Cache, "sources");

    // Whether a file was written here, and not part of the workspace.
    internal static bool Holds(string path, PackageStore store) =>
        path.StartsWith(Folder(store) + Path.DirectorySeparatorChar, StringComparison.Ordinal);

    internal static Definition Open(
        ISymbol symbol, IReadOnlyList<string> implementation, string root, PackageStore store, Decompiling decompiling)
    {
        symbol = Declared(symbol);
        var type = symbol as INamedTypeSymbol ?? symbol.ContainingType;
        if (type?.ContainingAssembly == null)
            throw new LookupException("There is no single definition to open for this name.");
        var outer = type;
        string? withheld = null;
        while (outer.ContainingType != null) outer = outer.ContainingType;
        var assembly = type.ContainingAssembly.Identity;
        var version = assembly.Version.ToString(3);

        var compilation = Compile([], implementation);
        var candidates = compilation.GetTypesByMetadataName(MetadataName(outer));
        var found = candidates.FirstOrDefault(candidate => candidate.ContainingAssembly.Name == assembly.Name) ??
            candidates.FirstOrDefault(candidate => candidate.DeclaredAccessibility == Accessibility.Public);
        var path = found == null ? null
            : (compilation.GetMetadataReference(found.ContainingAssembly) as PortableExecutableReference)?.FilePath;

        if (found != null && path != null)
        {
            var id = symbol.OriginalDefinition.GetDocumentationCommentId() ?? "";
            var matches = DocumentationCommentId.GetSymbolsForDeclarationId(id, compilation);
            var target = matches.FirstOrDefault(match =>
                SymbolEqualityComparer.Default.Equals(match.ContainingAssembly, found.ContainingAssembly)) ?? found;
            var targetType = target as INamedTypeSymbol ?? target.ContainingType;

            if (Original(path, targetType, target, symbol, store) is { } original)
                return Write(original.Text, original.Offset, DocumentKind.Original, original.Name);

            var isReferenceOnly = found.ContainingAssembly.GetAttributes()
                .Any(attribute => attribute.AttributeClass?.Name == "ReferenceAssemblyAttribute");
            if (!isReferenceOnly)
            {
                // The package's license and its author come first, then what the person has agreed to.
                withheld = !Licenses.IsOpenSource(path, store.Cache) ? Withheld.License
                    : Decompiler.OptsOut(found.ContainingAssembly) ? Withheld.Marked
                    : decompiling == Decompiling.Never ? Withheld.Declined : null;
                if (withheld == null && decompiling == Decompiling.Ask)
                    throw new DecompilingNotAsked(assembly.Name, version);
                if (withheld == null && Decompiler.Decompile(path, implementation, MetadataName(outer)) is { } decompiled)
                    return Write(decompiled, Locate(decompiled), DocumentKind.Decompiled, outer.Name + ".cs");
            }
        }

        var signatures = Signatures.Write(outer);
        return Write(signatures, Locate(signatures), DocumentKind.Signatures, outer.Name + ".cs", withheld);

        // The member, or else the type it is in.
        int Locate(string text) => Declarations.Find(text, symbol) ?? Declarations.Find(text, type) ?? 0;

        Definition Write(string text, int offset, string kind, string name, string? reason = null)
        {
            var document = new ExternalDocument(kind, assembly.Name, version, reason);
            var note = new SourceNote(document, implementation).Write(store.Cache, root);
            // The text and its note are part of the name, so nothing replaces a file that is open: neither another version
            // of the text, nor the same text opened from a project that has other versions of its packages.
            var key = Convert.ToHexString(SHA256.HashData(
                [.. Encoding.UTF8.GetBytes($"{MetadataName(outer)}/{text}"), .. note]))[..16];
            var file = Path.Combine(Folder(store), key, name);
            Downloads.Save(file, Encoding.UTF8.GetBytes(text));
            Downloads.Save(SourceNote.Path(file), note);
            return new Definition(file, offset, document);
        }
    }

    // Follows a reference found inside external code.
    internal static Definition? Follow(
        string file, int offset, string root, FrameworkReferences references, PackageStore store, Decompiling decompiling)
    {
        var note = SourceNote.Read(file, store.Cache, root) ??
            throw new LookupException("This file's package information is no longer available.");
        // Without a downloaded .NET, the bundled reference assemblies still name everything in it.
        var implementation = note.Assemblies.Any(path => Path.GetFileName(path) == "System.Private.CoreLib.dll")
            ? note.Assemblies : Assemblies.Unify(note.Assemblies.Concat(references.All));
        var text = File.ReadAllText(file);
        var tree = CSharpSyntaxTree.ParseText(text, ParseOptions, file);
        var usings = CSharpSyntaxTree.ParseText(
            "global using System; global using System.Collections.Generic; global using System.IO; " +
            "global using System.Linq; global using System.Threading; global using System.Threading.Tasks;",
            ParseOptions);
        var compilation = Compile([tree, usings], implementation);
        if (offset < 0 || offset >= tree.Length) return null;
        var token = tree.GetRoot().FindToken(offset);
        if (!token.IsKind(SyntaxKind.IdentifierToken) || token.Parent is not SimpleNameSyntax name) return null;

        var model = compilation.GetSemanticModel(tree);
        // A package's own code uses its internal members. They are looked at only when nothing visible
        // matches, because many assemblies have internal types with the same names.
        var symbol = Resolve(model) ?? Resolve(compilation.GetSemanticModel(tree, ignoreAccessibility: true)) ??
            InOtherPart(compilation, model, name) ??
            throw new LookupException("The reference could not be resolved from this file.");
        var here = symbol.OriginalDefinition.Locations.FirstOrDefault(location => location.SourceTree == tree);
        if (here != null) return new Definition(file, here.SourceSpan.Start, note.Document);
        return Open(symbol, implementation, root, store, decompiling);

        ISymbol? Resolve(SemanticModel from) => SourceWorkspace.Symbol(from, name) ?? InThisFile(from, name);
    }

    // An extension method declared in this file is also in the compiled assembly, which makes a call to it
    // ambiguous. The one in this file is meant, in the overload that best takes the arguments.
    private static ISymbol? InThisFile(SemanticModel model, SimpleNameSyntax name)
    {
        SyntaxNode expression = name.Parent is MemberAccessExpressionSyntax member && member.Name == name
            ? member : name;
        var call = expression.Parent is InvocationExpressionSyntax invocation && invocation.Expression == expression
            ? invocation : null;
        var info = model.GetSymbolInfo((SyntaxNode?)call ?? name);
        if (info.CandidateReason is not (CandidateReason.Ambiguous or CandidateReason.OverloadResolutionFailure))
            return null;
        var here = info.CandidateSymbols.Where(candidate =>
            Declared(candidate).Locations.Any(location => location.SourceTree == model.SyntaxTree)).ToList();
        if (call == null) return here.FirstOrDefault();

        var arguments = call.ArgumentList.Arguments;
        return here.OfType<IMethodSymbol>()
            .Where(method => arguments.Count <= method.Parameters.Length &&
                method.Parameters.Skip(arguments.Count).All(parameter => parameter.IsOptional))
            .Select(method => (Method: method, Conversions: arguments.Zip(method.Parameters,
                (argument, parameter) => model.ClassifyConversion(argument.Expression, parameter.Type)).ToList()))
            .Where(match => match.Conversions.All(conversion => conversion.IsImplicit))
            .OrderByDescending(match => match.Conversions.Count(conversion => conversion.IsIdentity))
            .Select(match => match.Method)
            .FirstOrDefault() ?? here.FirstOrDefault();
    }

    // A published file often holds one part of a class. The rest is only known from the assembly.
    private static ISymbol? InOtherPart(CSharpCompilation compilation, SemanticModel model, SimpleNameSyntax name)
    {
        ITypeSymbol? type;
        if (name.Parent is MemberAccessExpressionSyntax member && member.Name == name)
            type = model.GetTypeInfo(member.Expression).Type ?? model.GetSymbolInfo(member.Expression).Symbol as ITypeSymbol;
        else
            type = name.FirstAncestorOrSelf<TypeDeclarationSyntax>() is { } declaration
                ? model.GetDeclaredSymbol(declaration) : null;

        for (var current = type as INamedTypeSymbol; current != null; current = current.BaseType)
        {
            var compiled = compilation.GetTypesByMetadataName(MetadataName(current.OriginalDefinition))
                .FirstOrDefault(candidate => candidate.Locations.All(location => location.IsInMetadata));
            if ((compiled ?? current).GetMembers(name.Identifier.ValueText).FirstOrDefault() is { } found)
                return found;
        }
        return null;
    }

    private static CSharpCompilation Compile(IEnumerable<SyntaxTree> trees, IEnumerable<string> assemblies) =>
        CSharpCompilation.Create("ExternalSource", trees, assemblies.Select(path => MetadataReference.CreateFromFile(path)),
            new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary, allowUnsafe: true,
                metadataImportOptions: MetadataImportOptions.All));

    // The declaration a reader would look for: not a generated accessor, not a constructed generic.
    private static ISymbol Declared(ISymbol symbol)
    {
        if (symbol is IAliasSymbol alias) symbol = alias.Target;
        if (symbol is IMethodSymbol { ReducedFrom: { } extension }) symbol = extension;
        symbol = symbol.OriginalDefinition;
        if (symbol is IMethodSymbol { AssociatedSymbol: { } owner }) symbol = owner;
        if (symbol.IsImplicitlyDeclared && symbol.ContainingType != null) symbol = symbol.ContainingType;
        return symbol;
    }

    internal static string MetadataName(INamedTypeSymbol type) =>
        type.ContainingType is { } parent ? $"{MetadataName(parent)}+{type.MetadataName}"
        : type.ContainingNamespace is { IsGlobalNamespace: false } space ? $"{space.ToDisplayString()}.{type.MetadataName}"
        : type.MetadataName;

    private static (string Name, string Text, int Offset)? Original(
        string assembly, INamedTypeSymbol type, ISymbol target, ISymbol symbol, PackageStore store)
    {
        try
        {
            // A type can be split over several files. Take the first one that declares what was asked for.
            (string Name, string Text, int Offset)? ofType = null;
            foreach (var (name, text) in SourceLink.Files(assembly, type, target, store.Cache))
            {
                // Without a better file, the others would only be a guess. Decompiled code is complete.
                if (text == null) return null;
                if (Declarations.Find(text, symbol) is { } offset) return (name, text, offset);
                if (ofType == null && Declarations.Find(text, symbol.ContainingType ?? symbol) is { } nearby)
                    ofType = (name, text, nearby);
            }
            return ofType;
        }
        catch (Exception)
        {
            return null;
        }
    }
}
