using System.Reflection.PortableExecutable;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using ICSharpCode.Decompiler;
using ICSharpCode.Decompiler.CSharp;
using ICSharpCode.Decompiler.Metadata;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;
using FullTypeName = ICSharpCode.Decompiler.TypeSystem.FullTypeName;

// Kind is "original", "decompiled" or "signatures". Reason says why signatures are shown in place of decompiled
// code: "license", "marked" or "declined".
internal sealed record ExternalDocument(string Kind, string Assembly, string Version, string? Reason = null);

// Code from outside the workspace, written to a file the reader can show. A note beside each file records
// which assemblies it came with, so references inside it can be followed too.
internal static class ExternalSource
{
    internal static readonly CSharpParseOptions ParseOptions = CSharpParseOptions.Default
        .WithLanguageVersion(Microsoft.CodeAnalysis.CSharp.LanguageVersion.Preview)
        .WithPreprocessorSymbols(new[] { "NET", "NETCOREAPP", "NET10_0" }
            .Concat(Enumerable.Range(5, 6).Select(version => $"NET{version}_0_OR_GREATER")));

    internal static Definition Open(
        ISymbol symbol, IReadOnlyList<string> implementation, PackageStore store, Decompiling decompiling)
    {
        symbol = Declared(symbol);
        var type = symbol as INamedTypeSymbol ?? symbol.ContainingType;
        if (type?.ContainingAssembly == null)
            throw new InvalidDataException("There is no single definition to open for this name.");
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
                return Write(original.Text, original.Offset, "original", original.Name);

            var isReferenceOnly = found.ContainingAssembly.GetAttributes()
                .Any(attribute => attribute.AttributeClass?.Name == "ReferenceAssemblyAttribute");
            if (!isReferenceOnly)
            {
                // The package's license and its author come first, then what the person has agreed to.
                withheld = !Licenses.IsOpenSource(path, store.Cache) ? "license"
                    : OptsOut(found.ContainingAssembly) ? "marked"
                    : decompiling == Decompiling.Never ? "declined" : null;
                if (withheld == null && decompiling == Decompiling.Ask)
                    throw new DecompilingNotAsked(assembly.Name, version);
                if (withheld == null && Decompile(path, implementation, MetadataName(outer)) is { } decompiled)
                    return Write(decompiled, Declarations.Find(decompiled, symbol) ?? 0, "decompiled", outer.Name + ".cs");
            }
        }

        var signatures = Signatures.Write(outer);
        return Write(signatures, Declarations.Find(signatures, symbol) ?? 0, "signatures", outer.Name + ".cs", withheld);

        Definition Write(string text, int offset, string kind, string name, string? reason = null)
        {
            var key = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(
                $"{assembly.Name}/{version}/{MetadataName(outer)}/{text}")))[..16];
            var file = Path.Combine(store.Cache, "sources", key, name);
            var document = new ExternalDocument(kind, assembly.Name, version, reason);
            Downloads.Save(file, Encoding.UTF8.GetBytes(text));
            Note.Save(file, document, implementation, store.Cache);
            return new Definition(file, offset, document);
        }
    }

    // Follows a reference found inside external code.
    internal static Definition? Follow(
        string file, int offset, IReadOnlyList<string> fallback, PackageStore store, Decompiling decompiling)
    {
        var note = Note.Read(file, store.Cache) ??
            throw new InvalidDataException("This file's package information is no longer available.");
        // Without a downloaded .NET, the bundled reference assemblies still name everything in it.
        var implementation = note.Assemblies.Any(path => Path.GetFileName(path) == "System.Private.CoreLib.dll")
            ? note.Assemblies : Assemblies.Unify(note.Assemblies.Concat(fallback));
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
            throw new InvalidDataException("The reference could not be resolved from this file.");
        var here = symbol.OriginalDefinition.Locations.FirstOrDefault(location => location.SourceTree == tree);
        if (here != null) return new Definition(file, here.SourceSpan.Start, note.Document);
        return Open(symbol, implementation, store, decompiling);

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
        CSharpCompilation.Create("ExternalSource", trees, assemblies.Select(SourceWorkspace.Reference),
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

    // An author can mark an assembly so that tools leave it alone. Visual Studio honors it, and so does this.
    private static bool OptsOut(IAssemblySymbol assembly) =>
        assembly.GetAttributes().Concat(assembly.Modules.SelectMany(module => module.GetAttributes()))
            .Any(attribute => attribute.AttributeClass?.ToDisplayString() == "System.Runtime.CompilerServices.SuppressIldasmAttribute");

    private static string? Decompile(string assembly, IReadOnlyList<string> implementation, string type)
    {
        try
        {
            var decompiler = new CSharpDecompiler(assembly, new Downloaded(implementation),
                new DecompilerSettings { ThrowOnAssemblyResolveErrors = false });
            return decompiler.DecompileTypeAsString(new FullTypeName(type));
        }
        catch (Exception)
        {
            return null;
        }
    }

    // Gives the decompiler the assemblies that were downloaded. Its own resolver searches the disk for an
    // installed .NET, which there isn't on an iPad and which throws in the simulator.
    private sealed class Downloaded(IReadOnlyList<string> paths) : IAssemblyResolver
    {
        private readonly ILookup<string, string> byName =
            paths.ToLookup(path => Path.GetFileNameWithoutExtension(path), StringComparer.OrdinalIgnoreCase);

        public MetadataFile? Resolve(IAssemblyReference reference) =>
            byName[reference.Name].FirstOrDefault() is { } path ? new PEFile(path, PEStreamOptions.PrefetchMetadata) : null;

        public MetadataFile? ResolveModule(MetadataFile mainModule, string moduleName) => null;

        public Task<MetadataFile?> ResolveAsync(IAssemblyReference reference) => Task.FromResult(Resolve(reference));

        public Task<MetadataFile?> ResolveModuleAsync(MetadataFile mainModule, string moduleName) =>
            Task.FromResult<MetadataFile?>(null);

        // The list of assemblies never changes, so there is nothing to hold still.
        public IDisposable BeginSnapshot() => Stream.Null;
    }

    // Paths are kept relative to the cache: iPadOS moves the app's container when the app is updated.
    private sealed record Note(ExternalDocument Document, IReadOnlyList<string> Assemblies)
    {
        internal static void Save(string file, ExternalDocument document, IEnumerable<string> assemblies, string cache)
        {
            using var stream = new MemoryStream();
            using (var writer = new Utf8JsonWriter(stream))
            {
                writer.WriteStartObject();
                writer.WriteString("kind", document.Kind);
                writer.WriteString("assembly", document.Assembly);
                writer.WriteString("version", document.Version);
                if (document.Reason != null) writer.WriteString("reason", document.Reason);
                writer.WriteStartArray("assemblies");
                foreach (var path in assemblies)
                    if (path.StartsWith(cache + Path.DirectorySeparatorChar, StringComparison.Ordinal))
                        writer.WriteStringValue(Path.GetRelativePath(cache, path));
                writer.WriteEndArray();
                writer.WriteEndObject();
            }
            Downloads.Save(file + ".json", stream.ToArray());
        }

        internal static Note? Read(string file, string cache)
        {
            if (!File.Exists(file + ".json")) return null;
            using var json = JsonDocument.Parse(File.ReadAllBytes(file + ".json"));
            var root = json.RootElement;
            return new Note(
                new ExternalDocument(root.GetProperty("kind").GetString()!, root.GetProperty("assembly").GetString()!,
                    root.GetProperty("version").GetString()!,
                    root.TryGetProperty("reason", out var reason) ? reason.GetString() : null),
                root.GetProperty("assemblies").EnumerateArray()
                    .Select(value => Path.Combine(cache, value.GetString()!)).Where(File.Exists).ToList());
        }
    }
}
