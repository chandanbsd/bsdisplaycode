using System.Xml.Linq;
using NuGet.Frameworks;
using NuGet.Versioning;

// An unpacked package on disk.
internal sealed record Package(string Id, NuGetVersion Version, string Directory)
{
    internal bool IsRuntime => Id.Contains(".App.Runtime.", StringComparison.OrdinalIgnoreCase);

    // What a project compiles against.
    internal IEnumerable<string> ReferenceAssemblies(NuGetFramework framework) =>
        Nearest("ref", framework) ?? Nearest("lib", framework) ?? [];

    // What holds the method bodies.
    internal IEnumerable<string> ImplementationAssemblies(NuGetFramework framework)
    {
        if (IsRuntime)
        {
            var runtimes = Path.Combine(Directory, "runtimes");
            return System.IO.Directory.Exists(runtimes)
                ? System.IO.Directory.EnumerateFiles(runtimes, "*.dll", SearchOption.AllDirectories)
                    .Where(Assemblies.IsManaged)
                : [];
        }
        foreach (var platform in new[] { "ios", "osx", "unix" })
            if (Nearest(Path.Combine("runtimes", platform, "lib"), framework) is { } specific)
                return specific;
        return Nearest("lib", framework) ?? Nearest("ref", framework) ?? [];
    }

    internal IEnumerable<Dependency> Dependencies(NuGetFramework framework)
    {
        var dependencies = Metadata()?.Elements().FirstOrDefault(element => element.Name.LocalName == "dependencies");
        if (dependencies == null) return [];
        var groups = dependencies.Elements().Where(element => element.Name.LocalName == "group").ToList();
        var entries = groups.Count == 0 ? dependencies.Elements() : Group(groups, framework)?.Elements() ?? [];
        return entries.Where(element => element.Name.LocalName == "dependency" && element.Attribute("id") != null)
            .Select(element => new Dependency((string)element.Attribute("id")!,
                VersionRange.TryParse((string?)element.Attribute("version") ?? "", out var range) ? range : VersionRange.All))
            .ToList();
    }

    internal bool UsesAspNet(NuGetFramework framework)
    {
        var references = Metadata()?.Elements().FirstOrDefault(element => element.Name.LocalName == "frameworkReferences");
        var groups = references?.Elements().ToList();
        return groups != null && Group(groups, framework)?.Elements()
            .Any(element => (string?)element.Attribute("name") == "Microsoft.AspNetCore.App") == true;
    }

    private XElement? Metadata()
    {
        var manifest = System.IO.Directory.EnumerateFiles(Directory, "*.nuspec").FirstOrDefault();
        return manifest == null ? null
            : XDocument.Load(manifest).Root?.Elements().FirstOrDefault(element => element.Name.LocalName == "metadata");
    }

    private static XElement? Group(List<XElement> groups, NuGetFramework framework)
    {
        var byFramework = new Dictionary<NuGetFramework, XElement>();
        foreach (var group in groups)
        {
            var name = (string?)group.Attribute("targetFramework");
            byFramework[name == null ? NuGetFramework.AnyFramework : NuGetFramework.Parse(name)] = group;
        }
        var nearest = new FrameworkReducer().GetNearest(framework, byFramework.Keys);
        return nearest != null ? byFramework[nearest] : byFramework.GetValueOrDefault(NuGetFramework.AnyFramework);
    }

    private IEnumerable<string>? Nearest(string kind, NuGetFramework framework)
    {
        var parent = Path.Combine(Directory, kind);
        if (!System.IO.Directory.Exists(parent)) return null;
        var byFramework = new Dictionary<NuGetFramework, string>();
        foreach (var folder in System.IO.Directory.EnumerateDirectories(parent))
            byFramework[NuGetFramework.ParseFolder(Path.GetFileName(folder))] = folder;
        var nearest = new FrameworkReducer().GetNearest(framework, byFramework.Keys);
        if (nearest != null) return System.IO.Directory.EnumerateFiles(byFramework[nearest], "*.dll");
        // Old packages put assemblies directly in lib.
        var loose = System.IO.Directory.EnumerateFiles(parent, "*.dll").ToList();
        return loose.Count > 0 ? loose : null;
    }
}
