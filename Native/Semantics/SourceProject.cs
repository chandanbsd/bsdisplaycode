using System.Text.RegularExpressions;
using System.Xml;
using System.Xml.Linq;
using Microsoft.CodeAnalysis.CSharp;

internal sealed class SourceProject
{
    private readonly Dictionary<string, string> properties = new(StringComparer.OrdinalIgnoreCase);
    private readonly List<string> includes = [];
    private readonly List<string> excludes = [];
    private readonly List<string> projectPaths = [];
    private readonly List<string> metadataPaths = [];
    private readonly List<string> usings = [];
    private readonly HashSet<string> frameworkSymbols = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Regex> globs = new(StringComparer.Ordinal);
    private readonly bool sdkProject;
    private readonly string workspaceRoot;

    internal string Path { get; }
    internal string Directory => System.IO.Path.GetDirectoryName(Path)!;
    internal string AssemblyName => Get("AssemblyName", System.IO.Path.GetFileNameWithoutExtension(Path));
    internal LanguageVersion Language =>
        LanguageVersionFacts.TryParse(Get("LangVersion", "default"), out var version) ? version : LanguageVersion.Default;
    internal bool AllowUnsafe => Enabled(Get("AllowUnsafeBlocks"));
    internal IEnumerable<string> ProjectPaths => projectPaths;
    internal IEnumerable<string> MetadataPaths => metadataPaths;
    internal IEnumerable<string> Defines =>
        Get("DefineConstants").Split([';', ','], StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries)
            .Concat(frameworkSymbols).Distinct(StringComparer.Ordinal).Where(SyntaxFacts.IsValidIdentifier);

    internal string GlobalUsings
    {
        get
        {
            IEnumerable<string> imports = usings;
            if (Enabled(Get("ImplicitUsings")))
                imports = imports.Concat(["System", "System.Collections.Generic", "System.IO", "System.Linq",
                    "System.Net.Http", "System.Threading", "System.Threading.Tasks"]);
            return string.Join("\n", imports.Distinct(StringComparer.Ordinal).Select(name => $"global using {name};"));
        }
    }

    private SourceProject(string path, string workspaceRoot, bool sdkProject)
    {
        Path = path;
        this.workspaceRoot = workspaceRoot;
        this.sdkProject = sdkProject;
        properties["Configuration"] = "Debug";
        properties["Platform"] = "AnyCPU";
        properties["MSBuildProjectDirectory"] = Directory;
        properties["MSBuildProjectName"] = System.IO.Path.GetFileNameWithoutExtension(path);
        properties["MSBuildProjectFullPath"] = path;
    }

    internal static SourceProject Read(string path, string root)
    {
        var document = Load(path);
        var project = new SourceProject(path, root, document.Attribute("Sdk") != null || document.Elements().Any(element => element.Name.LocalName == "Sdk"));
        if (project.FindDirectoryBuildFile("Directory.Build.props") is { } props)
            project.Evaluate(Load(props), props, propertiesOnly: true);
        project.Evaluate(document, path, propertiesOnly: true);
        project.ChooseFramework();
        if (project.FindDirectoryBuildFile("Directory.Build.props") is { } sharedProps)
            project.Evaluate(Load(sharedProps), sharedProps, propertiesOnly: true);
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

    private void Evaluate(XElement document, string source, bool propertiesOnly)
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
            if (SourceWorkspace.IsWorkspaceFile(workspaceRoot, candidate)) return candidate;
            if (current == workspaceRoot) return null;
            var parent = System.IO.Path.GetDirectoryName(current);
            if (parent == null || parent == current) return null;
            current = parent;
        }
    }

    private static XElement Load(string path)
    {
        using var reader = XmlReader.Create(path, new XmlReaderSettings { DtdProcessing = DtdProcessing.Prohibit, XmlResolver = null });
        return XDocument.Load(reader).Root ?? throw new InvalidDataException("A C# project file is empty.");
    }

    private string Get(string name, string fallback = "") => properties.GetValueOrDefault(name, fallback);
    private static bool Enabled(string value) => value.Equals("true", StringComparison.OrdinalIgnoreCase) ||
        value.Equals("enable", StringComparison.OrdinalIgnoreCase);
    private static bool Disabled(string value) => value.Equals("false", StringComparison.OrdinalIgnoreCase) ||
        value.Equals("disable", StringComparison.OrdinalIgnoreCase);
}
