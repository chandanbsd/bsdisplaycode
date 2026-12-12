using System.Collections.Immutable;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;
using Microsoft.CodeAnalysis.CSharp.Syntax;

internal sealed record Definition(string Path, int Offset, ExternalDocument? External = null);

internal sealed class SourceWorkspace
{
    private static readonly EnumerationOptions SourceEnumeration = new()
    {
        RecurseSubdirectories = true,
        AttributesToSkip = FileAttributes.ReparsePoint,
        IgnoreInaccessible = true
    };

    private readonly string root;
    private readonly PackageStore store;
    private readonly ImmutableArray<string> framework;
    private readonly ImmutableArray<string> aspNet;
    private readonly Dictionary<string, SourceProject> projects = new(StringComparer.Ordinal);
    private readonly Dictionary<string, CSharpCompilation> compilations = new(StringComparer.Ordinal);
    private readonly HashSet<string> compiling = new(StringComparer.Ordinal);
    private readonly string[] sources;

    internal SourceWorkspace(string root, string referenceDirectory, PackageStore store)
    {
        this.root = Path.GetFullPath(root);
        this.store = store;
        framework = References(referenceDirectory);
        aspNet = References(Path.Combine(referenceDirectory, "AspNetCore"));
        sources = EnumerateSource(this.root, "*.cs").ToArray();
        foreach (var path in EnumerateSource(this.root, "*.csproj"))
            projects[path] = SourceProject.Read(path, this.root);
    }

    internal Definition? FindDefinition(string file, int offset, Decompiling decompiling)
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

        var project = matching.Length == 1 ? matching[0] : null;
        var compilation = project != null
            ? Build(project)
            : CSharpCompilation.Create(
                "LooseSource",
                (projects.Count == 0 ? sources : [file]).Select(path => Parse(path, CSharpParseOptions.Default)),
                framework.Concat(aspNet).Select(Reference),
                new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary));
        var tree = compilation.SyntaxTrees.FirstOrDefault(tree => tree.FilePath == file);
        if (tree == null || offset < 0 || offset >= tree.Length) return null;
        var token = tree.GetRoot().FindToken(offset);
        if (!token.IsKind(SyntaxKind.IdentifierToken)) return null;
        var model = compilation.GetSemanticModel(tree);
        var name = token.Parent as SimpleNameSyntax;
        if (name == null) return null;

        var symbol = Symbol(model, name);
        if (symbol == null)
            throw new InvalidDataException(project != null && Packages(project).Missing
                ? "Some packages this project uses aren't downloaded, so this reference can't be resolved yet."
                : "The reference could not be resolved with the available project settings and references.");

        var declaration = symbol.OriginalDefinition.Locations.FirstOrDefault(location =>
            location.IsInSource && location.SourceTree is { } source && IsWorkspaceFile(root, source.FilePath));
        if (declaration?.SourceTree is { } declarationTree)
            return new Definition(Path.GetRelativePath(root, declarationTree.FilePath), declaration.SourceSpan.Start);

        return ExternalSource.Open(symbol, Implementation(project), store, decompiling);
    }

    internal static ISymbol? Symbol(SemanticModel model, SimpleNameSyntax name)
    {
        var symbol = model.GetSymbolInfo(name).Symbol;
        var expression = name.Parent is MemberAccessExpressionSyntax member && member.Name == name
            ? (SyntaxNode)member : name;
        if (expression.Parent is InvocationExpressionSyntax call && call.Expression == expression)
        {
            var info = model.GetSymbolInfo(call);
            // Inside external code, members the file can't legally see still have one clear target.
            symbol = info.Symbol ?? (info.CandidateReason == CandidateReason.Inaccessible
                ? info.CandidateSymbols.FirstOrDefault() : null);
        }
        else if (symbol == null)
        {
            var info = model.GetSymbolInfo(name);
            if (info.CandidateReason is CandidateReason.Inaccessible or CandidateReason.MemberGroup)
                symbol = info.CandidateSymbols.FirstOrDefault();
        }
        return symbol;
    }

    // The project and every project it references, directly or through another one.
    private List<SourceProject> Closure(SourceProject project)
    {
        var found = new List<SourceProject> { project };
        var seen = new HashSet<SourceProject> { project };
        for (var index = 0; index < found.Count; index++)
            foreach (var path in found[index].ProjectPaths)
                if (FindProject(path) is { } dependency && seen.Add(dependency))
                    found.Add(dependency);
        return found;
    }

    // Projects written on Windows often disagree with the folders about letter case.
    private SourceProject? FindProject(string path) =>
        projects.GetValueOrDefault(path) ??
        projects.Values.FirstOrDefault(project => project.Path.Equals(path, StringComparison.OrdinalIgnoreCase));

    private (List<Package> Found, bool Missing) Packages(SourceProject project)
    {
        var missing = false;
        var found = PackageStore.Resolve(DirectPackages(Closure(project)), project.Framework, dependency =>
        {
            var package = store.Installed(dependency);
            missing |= package == null;
            return Task.FromResult(package);
        }).GetAwaiter().GetResult();
        return (found, missing);
    }

    // Package references flow along project references. The first project in the list has the final say.
    internal static List<Dependency> DirectPackages(IReadOnlyList<SourceProject> closure)
    {
        var chosen = new Dictionary<string, Dependency>(StringComparer.OrdinalIgnoreCase);
        var own = closure[0].Packages.Select(dependency => dependency.Id).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach (var dependency in closure.SelectMany(project => project.Packages))
            if (!chosen.TryGetValue(dependency.Id, out var existing) ||
                !own.Contains(dependency.Id) && IsNewer(dependency, existing))
                chosen[dependency.Id] = dependency;
        return chosen.Values.ToList();
    }

    private static bool IsNewer(Dependency candidate, Dependency existing) =>
        candidate.Range.MinVersion is { } version &&
        (existing.Range.MinVersion is not { } other || version > other);

    internal List<List<SourceProject>> Closures() => projects.Values.Select(Closure).ToList();

    private bool UsesAspNet(SourceProject project, IEnumerable<Package> packages) =>
        Closure(project).Any(member => member.UsesAspNet) ||
        packages.Any(package => package.UsesAspNet(project.Framework));

    // The assemblies that hold the code behind a project's references.
    private List<string> Implementation(SourceProject? project)
    {
        var packages = project == null ? [] : Packages(project).Found;
        var assemblies = new List<string>();
        var usesAspNet = project == null || UsesAspNet(project, packages);
        foreach (var runtime in new[] { false, true })
            if ((!runtime || usesAspNet) && store.Installed(PackageStore.Runtime(runtime)) is { } pack)
                assemblies.AddRange(pack.ImplementationAssemblies(NuGet.Frameworks.NuGetFramework.ParseFolder("net10.0")));
        if (project != null)
        {
            foreach (var package in packages)
                assemblies.AddRange(package.ImplementationAssemblies(project.Framework));
            assemblies.AddRange(Closure(project).SelectMany(member => member.MetadataPaths)
                .Where(path => IsWorkspaceFile(root, path)));
        }
        return Assemblies.Unify(assemblies);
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

            var closure = Closure(project);
            var packages = Packages(project).Found;
            var assemblies = framework.ToList();
            if (UsesAspNet(project, packages)) assemblies.AddRange(aspNet);
            assemblies.AddRange(packages.SelectMany(package => package.ReferenceAssemblies(project.Framework)));
            assemblies.AddRange(closure.SelectMany(member => member.MetadataPaths)
                .Where(path => IsWorkspaceFile(root, path)));
            var references = Assemblies.Unify(assemblies).Select(Reference).ToList();
            foreach (var dependency in closure.Skip(1))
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

    internal static MetadataReference Reference(string path) => MetadataReference.CreateFromFile(path);

    internal static ImmutableArray<string> References(string directory) =>
        Directory.Exists(directory) ? [.. Directory.EnumerateFiles(directory, "*.dll")] : [];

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

    internal static IEnumerable<string> EnumerateSource(string folder, string pattern) =>
        Directory.EnumerateFiles(folder, pattern, SourceEnumeration)
            .Where(path => !Path.GetRelativePath(folder, path).Split(Path.DirectorySeparatorChar)
                .Any(component => component is "bin" or "obj" or ".git" or "node_modules"));
}
