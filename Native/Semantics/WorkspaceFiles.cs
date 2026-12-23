// The files of an open folder. Links are never followed, because they can lead outside it.
internal static class WorkspaceFiles
{
    private static readonly EnumerationOptions Options = new()
    {
        RecurseSubdirectories = true,
        AttributesToSkip = FileAttributes.ReparsePoint,
        IgnoreInaccessible = true
    };

    // Files that match a pattern, without build output and installed packages.
    internal static IEnumerable<string> Enumerate(string root, string pattern) =>
        Directory.EnumerateFiles(root, pattern, Options)
            .Where(path => !Path.GetRelativePath(root, path).Split(Path.DirectorySeparatorChar)
                .Any(component => component is "bin" or "obj" or ".git" or "node_modules"));

    // Whether a path that a project names is a file inside the folder, reached without a link.
    internal static bool Contains(string root, string path)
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
}
