using System.Collections.Immutable;

// The reference assemblies of .NET and ASP.NET Core that the app carries.
internal sealed record FrameworkReferences(ImmutableArray<string> Core, ImmutableArray<string> AspNet)
{
    internal IEnumerable<string> All => Core.Concat(AspNet);

    internal static FrameworkReferences In(string directory) =>
        new(Assemblies(directory), Assemblies(Path.Combine(directory, "AspNetCore")));

    private static ImmutableArray<string> Assemblies(string directory) =>
        Directory.Exists(directory) ? [.. Directory.EnumerateFiles(directory, "*.dll")] : [];
}
