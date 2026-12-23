using NuGet.Frameworks;
using NuGet.Versioning;

public class PackageTests
{
    private static readonly NuGetFramework Net10 = NuGetFramework.ParseFolder("net10.0");

    [Fact]
    public void FindsTheBestInstalledVersionInARange()
    {
        using var workspace = new TestWorkspace();
        foreach (var version in new[] { "1.0.0", "1.5.0", "2.0.0" }) workspace.Cache($"packages/demo/{version}/demo.nuspec", "<package/>");
        Package? Installed(string range) => workspace.Store.Installed(new Dependency("Demo", VersionRange.Parse(range)));
        Assert.Equal("1.0.0", Installed("1.0.0")!.Version.ToString());
        Assert.Equal("1.5.0", Installed("1.*")!.Version.ToString());
        Assert.Null(Installed("3.0.0"));
        Assert.Null(workspace.Store.Installed(new Dependency("../demo", VersionRange.All)));
    }

    [Fact]
    public void ChoosesTheNearestFramework()
    {
        using var workspace = new TestWorkspace();
        foreach (var framework in new[] { "netstandard2.0", "net8.0", "net48" })
            workspace.Cache($"packages/demo/1.0.0/lib/{framework}/demo.dll", "");
        workspace.Cache("packages/demo/1.0.0/demo.nuspec", """
            <package><metadata><dependencies>
              <group targetFramework="net8.0"><dependency id="Modern" version="1.0.0" /></group>
              <group targetFramework="net48"><dependency id="Old" version="1.0.0" /></group>
            </dependencies></metadata></package>
            """);
        var package = workspace.Store.Installed(new Dependency("demo", VersionRange.All))!;
        Assert.Equal("net8.0", Path.GetFileName(Path.GetDirectoryName(Assert.Single(package.ReferenceAssemblies(Net10)))));
        Assert.Equal("Modern", Assert.Single(package.Dependencies(Net10)).Id);
    }

    [Fact]
    public async Task ADirectReferenceOutranksATransitiveOne()
    {
        using var workspace = new TestWorkspace();
        workspace.Cache("packages/app/1.0.0/app.nuspec", """
            <package><metadata><dependencies><dependency id="Shared" version="2.0.0" /></dependencies></metadata></package>
            """);
        foreach (var version in new[] { "1.0.0", "2.0.0" }) workspace.Cache($"packages/shared/{version}/shared.nuspec", "<package/>");
        Dependency[] direct = [new("App", VersionRange.Parse("1.0.0")), new("Shared", VersionRange.Parse("[1.0.0]"))];
        var packages = await PackageStore.Resolve(direct, Net10, dependency => Task.FromResult(workspace.Store.Installed(dependency)));
        Assert.Equal("1.0.0", packages.Single(package => package.Id == "Shared").Version.ToString());
    }

    [Fact]
    public void AWorkspaceWithoutCSharpDownloadsNothing()
    {
        using var workspace = new TestWorkspace(("README.md", "# Hello"));
        var reported = false;
        Assert.Empty(Restore.Run(workspace.Root, TestWorkspace.References, workspace.Store, (_, _) => reported = true));
        Assert.False(reported);
    }
}
