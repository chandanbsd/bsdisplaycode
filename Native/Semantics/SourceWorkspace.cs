using System.Collections.Immutable;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

internal sealed class SourceWorkspace
{
    private static readonly EnumerationOptions SourceEnumeration = new()
    {
        RecurseSubdirectories = true,
        AttributesToSkip = FileAttributes.ReparsePoint,
        IgnoreInaccessible = true
    };

    private readonly string root;
    private readonly ImmutableArray<MetadataReference> framework;
    private readonly Dictionary<string, SourceProject> projects = new(StringComparer.Ordinal);
    private readonly Dictionary<string, CSharpCompilation> compilations = new(StringComparer.Ordinal);
    private readonly HashSet<string> compiling = new(StringComparer.Ordinal);
    private readonly string[] sources;

    internal SourceWorkspace(string root, string referenceDirectory)
    {
        this.root = Path.GetFullPath(root);
        framework = Directory.EnumerateFiles(referenceDirectory, "*.dll")
            .Select(path => (MetadataReference)MetadataReference.CreateFromFile(path)).ToImmutableArray();
        sources = EnumerateSource(this.root, "*.cs").ToArray();
        foreach (var path in EnumerateSource(this.root, "*.csproj"))
            projects[path] = SourceProject.Read(path, this.root);
    }

    internal (string Path, int Offset)? FindDefinition(string file, int offset)
    {
        file = Path.GetFullPath(file);
        if (!IsWorkspaceFile(root, file)) return null;

        var matching = projects.Values.Where(project => project.Contains(file)).ToArray();
        if (matching.Length > 1)
        {
            var nearest = matching.OrderByDescending(project => project.Directory.Length).ToArray();
            if (nearest[0].Directory.Length == nearest[1].Directory.Length)
                throw new InvalidDataException("This file belongs to multiple projects in the same folder. Its active project is ambiguous.");
            matching = [nearest[0]];
        }

        var compilation = matching.Length == 1
            ? Build(matching[0])
            : CSharpCompilation.Create(
                "LooseSource",
                (projects.Count == 0 ? sources : [file]).Select(path => Parse(path, CSharpParseOptions.Default)),
                framework,
                new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary));
        var tree = compilation.SyntaxTrees.FirstOrDefault(tree => tree.FilePath == file);
        if (tree == null || offset < 0 || offset >= tree.Length) return null;
        var token = tree.GetRoot().FindToken(offset);
        if (!token.IsKind(SyntaxKind.IdentifierToken)) return null;
        var model = compilation.GetSemanticModel(tree);
        var name = token.Parent as SimpleNameSyntax;
        if (name == null) return null;

        ISymbol? symbol = model.GetSymbolInfo(name).Symbol;
        var expression = name.Parent is MemberAccessExpressionSyntax member && member.Name == name
            ? (SyntaxNode)member : name;
        if (expression.Parent is InvocationExpressionSyntax call && call.Expression == expression)
            symbol = model.GetSymbolInfo(call).Symbol;

        if (symbol == null)
            throw new InvalidDataException("The reference could not be resolved with the available project settings and references.");

        var declaration = symbol.OriginalDefinition.Locations.FirstOrDefault(location =>
            location.IsInSource && location.SourceTree is { } source && IsWorkspaceFile(root, source.FilePath));
        if (declaration?.SourceTree is { } declarationTree)
            return (Path.GetRelativePath(root, declarationTree.FilePath), declaration.SourceSpan.Start);

        throw new InvalidDataException("The definition resolves to an assembly whose source is outside this repository.");
    }

    private CSharpCompilation Build(SourceProject project)
    {
        if (compilations.TryGetValue(project.Path, out var existing)) return existing;
        if (!compiling.Add(project.Path))
            throw new InvalidDataException("A circular project reference prevents definition lookup.");

        try
        {
            var parseOptions = CSharpParseOptions.Default
                .WithLanguageVersion(project.Language)
                .WithPreprocessorSymbols(project.Defines);
            var trees = sources.Where(project.Contains).Select(path => Parse(path, parseOptions)).ToList();
            if (project.GlobalUsings.Length > 0)
                trees.Add(CSharpSyntaxTree.ParseText(project.GlobalUsings, parseOptions));

            var references = framework.ToBuilder();
            foreach (var path in project.MetadataPaths.Where(path => IsWorkspaceFile(root, path)))
                references.Add(MetadataReference.CreateFromFile(path));
            foreach (var path in project.ProjectPaths)
                if (projects.TryGetValue(path, out var dependency))
                    references.Add(Build(dependency).ToMetadataReference());

            var compilation = CSharpCompilation.Create(project.AssemblyName, trees, references,
                new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary, allowUnsafe: project.AllowUnsafe));
            compilations[project.Path] = compilation;
            return compilation;
        }
        finally
        {
            compiling.Remove(project.Path);
        }
    }

    private static SyntaxTree Parse(string path, CSharpParseOptions options) =>
        CSharpSyntaxTree.ParseText(File.ReadAllText(path), options, path);

    internal static bool IsWorkspaceFile(string root, string path)
    {
        if (!File.Exists(path)) return false;
        var relative = Path.GetRelativePath(root, path);
        if (Path.IsPathRooted(relative) || relative == ".." || relative.StartsWith("../", StringComparison.Ordinal))
            return false;
        var current = root;
        foreach (var component in relative.Split(Path.DirectorySeparatorChar))
        {
            current = Path.Combine(current, component);
            if ((File.GetAttributes(current) & FileAttributes.ReparsePoint) != 0) return false;
        }
        return true;
    }

    private static IEnumerable<string> EnumerateSource(string folder, string pattern) =>
        Directory.EnumerateFiles(folder, pattern, SourceEnumeration)
            .Where(path => !Path.GetRelativePath(folder, path).Split(Path.DirectorySeparatorChar)
                .Any(component => component is "bin" or "obj" or ".git" or "node_modules"));
}
