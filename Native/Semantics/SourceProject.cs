using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Microsoft.CodeAnalysis.CSharp;
using NuGet.Frameworks;
using NuGet.Versioning;

// A .csproj file with the shared files around it, evaluated as data. Conditions, properties and items are understood in
// their common literal forms, and targets and tasks never run.
internal sealed class SourceProject
{
    private readonly Dictionary<string, string> properties = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<string> includes = [];
    private readonly List<string> excludes = [];
    private readonly List<string> projectPaths = [];
    private readonly List<string> metadataPaths = [];
    private readonly List<string> usings = [];
    private readonly HashSet<string> frameworkSymbols = new(StringComparer.Ordinal);
    private readonly Dictionary<string, string> packages = new(StringComparer.OrdinalIgnoreCase);
    private readonly Dictionary<string, string> centralVersions = new(StringComparer.OrdinalIgnoreCase);
    private bool referencesAspNet;
    private readonly Dictionary<string, Regex> globs = new(StringComparer.Ordinal);
    private readonly bool sdkProject;
    private readonly string sdk;
    private readonly string workspaceRoot;

    internal string Path { get; }
    internal string Directory => System.IO.Path.GetDirectoryName(Path)!;
    internal string AssemblyName => Get("AssemblyName", System.IO.Path.GetFileNameWithoutExtension(Path));
    internal LanguageVersion Language =>
        LanguageVersionFacts.TryParse(Get("LangVersion", "default"), out var version) ? version : LanguageVersion.Default;
    internal bool AllowUnsafe => Enabled(Get("AllowUnsafeBlocks"));
    internal IEnumerable<string> ProjectPaths => projectPaths;
    internal IEnumerable<string> MetadataPaths => metadataPaths;
    internal bool UsesAspNet => referencesAspNet || IsSdk("Microsoft.NET.Sdk.Web");
    internal NuGetFramework Framework => NuGetFramework.ParseFolder(Get("TargetFramework", "net10.0"));

    internal IEnumerable<Dependency> Packages
    {
        get
        {
            foreach (var (id, declared) in packages)
            {
                var version = declared.Length > 0 ? declared : centralVersions.GetValueOrDefault(id, "");
                // With no version to be found, the latest stable one is the best guess.
                if (VersionRange.TryParse(version.Length > 0 ? version : "*", out var range))
                    yield return new Dependency(id, range);
            }
        }
    }
    internal IEnumerable<string> Defines =>
        Get("DefineConstants").Split([';', ','], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Concat(frameworkSymbols).Distinct(StringComparer.Ordinal).Where(SyntaxFacts.IsValidIdentifier);

    internal string GlobalUsings
    {
        get
        {
            IEnumerable<string> imports = usings;
            if (Enabled(Get("ImplicitUsings")))
            {
                imports = imports.Concat(["System", "System.Collections.Generic", "System.IO", "System.Linq",
                    "System.Net.Http", "System.Threading", "System.Threading.Tasks"]);
                if (IsSdk("Microsoft.NET.Sdk.Web"))
                    imports = imports.Concat(["System.Net.Http.Json", "Microsoft.AspNetCore.Builder",
                        "Microsoft.AspNetCore.Hosting", "Microsoft.AspNetCore.Http", "Microsoft.AspNetCore.Routing"]);
                if (IsSdk("Microsoft.NET.Sdk.Web") || IsSdk("Microsoft.NET.Sdk.Worker"))
                    imports = imports.Concat(["Microsoft.Extensions.Configuration",
                        "Microsoft.Extensions.DependencyInjection", "Microsoft.Extensions.Hosting",
                        "Microsoft.Extensions.Logging"]);
            }
            return string.Join("\n", imports.Distinct(StringComparer.Ordinal).Select(name => $"global using {name};"));
        }
    }

    private SourceProject(string path, string workspaceRoot, bool sdkProject, string sdk)
    {
        Path = path;
        this.workspaceRoot = workspaceRoot;
        this.sdkProject = sdkProject;
        this.sdk = sdk;
        properties["Configuration"] = "Debug";
        properties["Platform"] = "AnyCPU";
        properties["MSBuildProjectDirectory"] = Directory;
        properties["MSBuildProjectName"] = System.IO.Path.GetFileNameWithoutExtension(path);
        properties["MSBuildProjectFullPath"] = path;
    }

    // A project that cannot be read is left out, so the others in the workspace still work.
    internal static SourceProject? TryRead(string path, string root)
    {
        try
        {
            return Read(path, root);
        }
        catch (Exception error) when (error is XmlException or IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    private static SourceProject Read(string path, string root)
    {
        var document = Load(path);
        var sdkElement = document.Elements().FirstOrDefault(element => element.Name.LocalName == "Sdk");
        var sdk = (string?)document.Attribute("Sdk") ?? (string?)sdkElement?.Attribute("Name") ?? "";
        var project = new SourceProject(path, root, document.Attribute("Sdk") != null || sdkElement != null, sdk);
        if (project.FindDirectoryBuildFile("Directory.Build.props") is { } props)
            project.Evaluate(Load(props), props, propertiesOnly: true);
        project.Evaluate(document, path, propertiesOnly: true);
        project.ChooseFramework();
        if (project.FindDirectoryBuildFile("Directory.Build.props") is { } sharedProps)
            project.Evaluate(Load(sharedProps), sharedProps, propertiesOnly: true);
        if (project.FindDirectoryBuildFile("Directory.Packages.props") is { } central)
        {
            var versions = Load(central);
            project.Evaluate(versions, central, propertiesOnly: true);
            project.Evaluate(versions, central, propertiesOnly: false);
        }
        if (project.FindDirectoryBuildFile("Directory.Build.props") is { } itemProps)
            project.Evaluate(Load(itemProps), itemProps, propertiesOnly: false);
        project.Evaluate(document, path, propertiesOnly: false);
        if (project.FindDirectoryBuildFile("Directory.Build.targets") is { } targets)
            project.Evaluate(Load(targets), targets, propertiesOnly: false);
        return project;
    }

    internal bool Contains(string source)
    {
        var relative = System.IO.Path.GetRelativePath(Directory, source).Replace('\\', '/');
        if (excludes.Any(pattern => Matches(pattern, relative))) return false;
        if (includes.Any(pattern => Matches(pattern, relative))) return true;
        return sdkProject && !Disabled(Get("EnableDefaultItems")) && !Disabled(Get("EnableDefaultCompileItems")) &&
            !relative.StartsWith("../", StringComparison.Ordinal) &&
            !relative.Split('/').Any(component => component.StartsWith('.') || component is "bin" or "obj") &&
            !Get("DefaultItemExcludes").Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
                .Any(pattern => Matches(pattern.Replace('\\', '/'), relative));
    }

    private void Evaluate(XElement document, string source, bool propertiesOnly, int depth = 0)
    {
        var previous = Get("MSBuildThisFileDirectory");
        properties["MSBuildThisFileDirectory"] = System.IO.Path.GetDirectoryName(source)! + System.IO.Path.DirectorySeparatorChar;
        try
        {
            foreach (var group in document.Elements())
            {
                if (!Applies(group)) continue;
                if (group.Name.LocalName == "PropertyGroup")
                {
                    foreach (var element in group.Elements().Where(Applies))
                        properties[element.Name.LocalName] = Expand(element.Value.Trim());
                }
                else if (!propertiesOnly && group.Name.LocalName == "ItemGroup")
                {
                    foreach (var item in group.Elements().Where(Applies)) AddItem(item);
                }
                else if (group.Name.LocalName == "Import" && depth < 8 && (string?)group.Attribute("Project") is { } project)
                {
                    var imported = System.IO.Path.GetFullPath(
                        Expand(project).Replace('\\', '/'), System.IO.Path.GetDirectoryName(source)!);
                    if (WorkspaceFiles.Contains(workspaceRoot, imported))
                        Evaluate(Load(imported), imported, propertiesOnly, depth + 1);
                }
            }
        }
        finally
        {
            properties["MSBuildThisFileDirectory"] = previous;
        }
    }

    private void AddItem(XElement item)
    {
        var include = Expand((string?)item.Attribute("Include") ?? "");
        switch (item.Name.LocalName)
        {
            case "Compile":
                includes.AddRange(Patterns(include));
                excludes.AddRange(Patterns(Expand((string?)item.Attribute("Remove") ?? "")));
                excludes.AddRange(Patterns(Expand((string?)item.Attribute("Exclude") ?? "")));
                break;
            case "ProjectReference":
                foreach (var reference in Patterns(include))
                {
                    if (!Disabled(item.Elements().FirstOrDefault(element => element.Name.LocalName == "ReferenceOutputAssembly")?.Value ?? ""))
                        projectPaths.Add(System.IO.Path.GetFullPath(reference, Directory));
                }
                break;
            case "PackageReference":
                foreach (var id in Names(include.Length > 0 ? include : Expand((string?)item.Attribute("Update") ?? "")))
                {
                    var version = Metadata(item, "VersionOverride") ?? Metadata(item, "Version");
                    if (include.Length > 0) packages[id] = version ?? packages.GetValueOrDefault(id, "");
                    else if (version != null && packages.ContainsKey(id)) packages[id] = version;
                }
                foreach (var id in Names(Expand((string?)item.Attribute("Remove") ?? ""))) packages.Remove(id);
                break;
            case "GlobalPackageReference":
                foreach (var id in Names(include)) packages[id] = Metadata(item, "Version") ?? "";
                break;
            case "PackageVersion":
                foreach (var id in Names(include)) centralVersions[id] = Metadata(item, "Version") ?? "";
                break;
            case "FrameworkReference":
                if (Names(include).Contains("Microsoft.AspNetCore.App", StringComparer.OrdinalIgnoreCase))
                    referencesAspNet = true;
                break;
            case "Reference":
                if (item.Elements().FirstOrDefault(element => element.Name.LocalName == "HintPath" && Applies(element)) is { } hint)
                    metadataPaths.Add(System.IO.Path.GetFullPath(Expand(hint.Value.Trim()).Replace('\\', '/'), Directory));
                break;
            case "Using":
                if (include.Length > 0)
                {
                    var alias = (string?)item.Attribute("Alias");
                    usings.Add(alias is { Length: > 0 } ? $"{alias} = {include}" :
                        Enabled((string?)item.Attribute("Static") ?? "") ? $"static {include}" : include);
                }
                break;
        }
    }

    private string? Metadata(XElement item, string name)
    {
        var value = (string?)item.Attribute(name) ??
            item.Elements().FirstOrDefault(element => element.Name.LocalName == name && Applies(element))?.Value;
        return value == null ? null : Expand(value.Trim());
    }

    private bool IsSdk(string name) => sdk.Split(';').Any(entry =>
        entry.Split('/')[0].Trim().Equals(name, StringComparison.OrdinalIgnoreCase));

    private static string[] Names(string value) =>
        value.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);

    private void ChooseFramework()
    {
        var framework = Get("TargetFramework", Get("TargetFrameworks").Split(';')[0]).Trim();
        properties["TargetFramework"] = framework;
        frameworkSymbols.Add("DEBUG");
        frameworkSymbols.Add("TRACE");

        var modern = Regex.Match(framework, @"^net(\d+)\.(\d+)(?:-([a-z]+))?");
        if (!modern.Success || !int.TryParse(modern.Groups[1].Value, out var major) || major < 5 || major > 50) return;
        frameworkSymbols.Add("NET");
        frameworkSymbols.Add($"NET{major}_{modern.Groups[2].Value}");
        for (var supported = 5; supported <= major; supported++) frameworkSymbols.Add($"NET{supported}_0_OR_GREATER");
        if (modern.Groups[3].Success) frameworkSymbols.Add(modern.Groups[3].Value.ToUpperInvariant());
    }

    private bool Applies(XElement element)
    {
        var condition = Expand((string?)element.Attribute("Condition") ?? "");
        if (condition.Length == 0) return true;
        return Regex.Split(condition, @"\s+Or\s+", RegexOptions.IgnoreCase).Any(disjunction =>
            Regex.Split(disjunction, @"\s+And\s+", RegexOptions.IgnoreCase).All(part =>
            {
                var compare = Regex.Match(part.Trim(), @"^['""]?([^'""]*?)['""]?\s*(==|!=)\s*['""]?([^'""]*?)['""]?$");
                if (!compare.Success) return Enabled(part.Trim());
                var equal = compare.Groups[1].Value.Equals(compare.Groups[3].Value, StringComparison.OrdinalIgnoreCase);
                return compare.Groups[2].Value == "==" ? equal : !equal;
            }));
    }

    private string Expand(string value) =>
        Regex.Replace(value, @"\$\(([A-Za-z0-9_.-]+)\)", match => Get(match.Groups[1].Value));

    private IEnumerable<string> Patterns(string value) =>
        value.Split(';', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Select(pattern => pattern.Replace('\\', '/'))
            .Select(pattern => System.IO.Path.IsPathRooted(pattern)
                ? System.IO.Path.GetRelativePath(Directory, pattern) : pattern);

    private bool Matches(string pattern, string path)
    {
        while (pattern.StartsWith("./", StringComparison.Ordinal)) pattern = pattern[2..];
        if (!globs.TryGetValue(pattern, out var matcher))
        {
            var regex = Regex.Escape(pattern)
                .Replace(@"\*\*/", "(?:.*/)?", StringComparison.Ordinal)
                .Replace(@"\*\*", ".*", StringComparison.Ordinal)
                .Replace(@"\*", "[^/]*", StringComparison.Ordinal)
                .Replace(@"\?", "[^/]", StringComparison.Ordinal);
            globs[pattern] = matcher = new Regex($"^{regex}$", RegexOptions.CultureInvariant | RegexOptions.NonBacktracking);
        }
        return matcher.IsMatch(path);
    }

    private string? FindDirectoryBuildFile(string name)
    {
        var current = Directory;
        while (true)
        {
            var candidate = System.IO.Path.Combine(current, name);
            if (WorkspaceFiles.Contains(workspaceRoot, candidate)) return candidate;
            if (current == workspaceRoot) return null;
            var parent = System.IO.Path.GetDirectoryName(current);
            if (parent == null || parent == current) return null;
            current = parent;
        }
    }

    private static XElement Load(string path)
    {
        using var reader = XmlReader.Create(path, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
        return XDocument.Load(reader).Root ?? throw new XmlException("The file is empty.");
    }

    private string Get(string name, string fallback = "") => properties.GetValueOrDefault(name, fallback);
    private static bool Enabled(string value) => value.Equals("true", StringComparison.OrdinalIgnoreCase) ||
        value.Equals("enable", StringComparison.OrdinalIgnoreCase);
    private static bool Disabled(string value) => value.Equals("false", StringComparison.OrdinalIgnoreCase) ||
        value.Equals("disable", StringComparison.OrdinalIgnoreCase);
}
