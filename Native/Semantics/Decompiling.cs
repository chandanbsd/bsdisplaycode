using System.Xml.Linq;

// What the person has allowed, passed in by the app for each lookup. Ask means the app has not asked yet.
internal enum Decompiling
{
    Never = 0,
    Allowed = 1,
    Ask = 2
}

// Decompiled code would be shown, but the person has not yet agreed to the waiver.
internal sealed class DecompilingNotAsked(string assembly, string version) : Exception("Decompiling has not been allowed.")
{
    internal string Assembly { get; } = assembly;
    internal string Version { get; } = version;
}

// A package's license decides whether its code may be decompiled, whatever the person has agreed to.
// Only a license that the package declares in its manifest, and that is open source, counts.
internal static class Licenses
{
    private static readonly HashSet<string> OpenSource = new(StringComparer.OrdinalIgnoreCase)
    {
        "0BSD", "AGPL-3.0", "AGPL-3.0-only", "AGPL-3.0-or-later", "Apache-2.0", "Artistic-2.0", "BlueOak-1.0.0",
        "BSD-2-Clause", "BSD-3-Clause", "BSL-1.0", "CC0-1.0", "EPL-1.0", "EPL-2.0", "GPL-2.0", "GPL-2.0-only",
        "GPL-2.0-or-later", "GPL-3.0", "GPL-3.0-only", "GPL-3.0-or-later", "ISC", "LGPL-2.1", "LGPL-2.1-only",
        "LGPL-2.1-or-later", "LGPL-3.0", "LGPL-3.0-only", "LGPL-3.0-or-later", "MIT", "MIT-0", "MPL-2.0",
        "MS-PL", "MS-RL", "PostgreSQL", "Python-2.0", "RPL-1.5", "Unlicense", "X11", "Zlib"
    };

    // The assembly must sit inside a downloaded package: <cache>/packages/<id>/<version>/...
    internal static bool IsOpenSource(string assembly, string cache)
    {
        try
        {
            var packages = Path.Combine(cache, "packages");
            var parts = Path.GetRelativePath(packages, assembly).Split(Path.DirectorySeparatorChar);
            if (parts.Length < 3 || parts[0] == ".." || Path.IsPathRooted(parts[0])) return false;
            var manifest = Directory.EnumerateFiles(Path.Combine(packages, parts[0], parts[1]), "*.nuspec").FirstOrDefault();
            if (manifest == null) return false;
            var license = XDocument.Load(manifest).Descendants().FirstOrDefault(element => element.Name.LocalName == "license");
            return license != null && (string?)license.Attribute("type") == "expression" && IsOpenSource(license.Value);
        }
        catch (Exception)
        {
            return false;
        }
    }

    // Every license named must be open source. A license file, a bare URL or no license at all is not enough.
    internal static bool IsOpenSource(string expression)
    {
        var identifiers = new List<string>();
        var exception = false;
        foreach (var token in expression.Split([' ', '\t', '\r', '\n', '(', ')'], StringSplitOptions.RemoveEmptyEntries))
        {
            if (exception) { exception = false; continue; }
            if (token is "AND" or "OR") continue;
            if (token == "WITH") { exception = true; continue; }
            identifiers.Add(token.TrimEnd('+'));
        }
        return identifiers.Count > 0 && identifiers.All(OpenSource.Contains);
    }
}
