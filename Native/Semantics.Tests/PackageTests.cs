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
        var (packages, _) = await PackageStore.Resolve(direct, Net10, dependency => Task.FromResult(workspace.Store.Installed(dependency)));
        Assert.Equal("1.0.0", packages.Single(package => package.Id == "Shared").Version.ToString());
    }

    // App uses Shared 1, which needs Old. Tool leads to Shared 2, which does not, and whose version wins.
    [Theory]
    [InlineData("App", "Tool")]
    [InlineData("Tool", "App")]
    public async Task WhatOnlyAReplacedVersionNeededIsLeftOut(params string[] direct)
    {
        using var workspace = new TestWorkspace();
        Install(workspace, "App", "1.0.0", ("Shared", "1.0.0"));
        Install(workspace, "Tool", "1.0.0", ("Between", "1.0.0"));
        Install(workspace, "Between", "1.0.0", ("Shared", "2.0.0"));
        Install(workspace, "Shared", "1.0.0", ("Old", "1.0.0"), ("Gone", "1.0.0"));
        Install(workspace, "Shared", "2.0.0");
        Install(workspace, "Old", "1.0.0");
        async Task<(string Found, int Missing)> Resolve(params string[] ids)
        {
            var (found, missing) = await PackageStore.Resolve(
                ids.Select(id => new Dependency(id, VersionRange.Parse("1.0.0"))).ToList(), Net10,
                dependency => Task.FromResult(workspace.Store.Installed(dependency)));
            return (string.Join(' ', found.Select(package => $"{package.Id}/{package.Version}").Order()), missing.Count);
        }
        Assert.Equal(("App/1.0.0 Between/1.0.0 Shared/2.0.0 Tool/1.0.0", 0), await Resolve(direct));
        Assert.Equal(("App/1.0.0 Between/1.0.0 Old/1.0.0 Shared/2.0.0 Tool/1.0.0", 0), await Resolve([.. direct, "Old"]));
        Assert.Equal(("App/1.0.0 Old/1.0.0 Shared/1.0.0", 1), await Resolve("App"));
    }

    // Shared 1 needs Loop, and Loop asks for Shared 2, which no longer needs Loop.
    [Fact]
    public async Task VersionsThatKeepReplacingEachOtherComeToAnEnd()
    {
        using var workspace = new TestWorkspace();
        Install(workspace, "App", "1.0.0", ("Shared", "1.0.0"));
        Install(workspace, "Shared", "1.0.0", ("Loop", "1.0.0"));
        Install(workspace, "Shared", "2.0.0");
        Install(workspace, "Loop", "1.0.0", ("Shared", "2.0.0"));
        var (found, _) = await PackageStore.Resolve([new("App", VersionRange.Parse("1.0.0"))], Net10,
            dependency => Task.FromResult(workspace.Store.Installed(dependency))).WaitAsync(TimeSpan.FromSeconds(10));
        Assert.Contains(found, package => package.Id == "Shared");
    }

    [Fact]
    public async Task NothingIsLeftRunningAfterAnError()
    {
        using var workspace = new TestWorkspace(("App.cs", "class App;"), ("App.csproj", """
            <Project Sdk="Microsoft.NET.Sdk">
              <PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup>
              <ItemGroup><PackageReference Include="Broken" Version="1.0.0" /></ItemGroup>
            </Project>
            """));
        workspace.Cache("packages/broken/1.0.0/broken.nuspec", "<package><metadata>");
        var runtime = new TaskCompletionSource<Package>(TaskCreationOptions.RunContinuationsAsynchronously);
        var broken = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var last = (Finished: 0, Total: 0);
        var restore = Task.Run(() => Restore.Run(workspace.Root, TestWorkspace.References, workspace.Store,
            (finished, total) => last = (finished, total),
            dependency =>
            {
                if (dependency.Id != "Broken") return runtime.Task;
                broken.SetResult();
                return Task.FromResult(workspace.Store.Installed(dependency)!);
            }));
        await broken.Task.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.NotSame(restore, await Task.WhenAny(restore, Task.Delay(500)));

        runtime.SetException(new PackageException("Offline."));
        var failures = await restore.WaitAsync(TimeSpan.FromSeconds(10));
        Assert.Equal([".NET", "Packages"], failures.Keys.Order());
        Assert.Equal((2, 2), last);
    }

    private static void Install(TestWorkspace workspace, string id, string version, params (string Id, string Version)[] needs) =>
        workspace.Cache($"packages/{id.ToLowerInvariant()}/{version}/{id}.nuspec",
            $"<package><metadata><dependencies>{string.Concat(needs.Select(need => $"<dependency id='{need.Id}' version='{need.Version}' />"))}</dependencies></metadata></package>");

    [Fact]
    public void AWorkspaceWithoutCSharpDownloadsNothing()
    {
        using var workspace = new TestWorkspace(("README.md", "# Hello"));
        var reported = false;
        Assert.Empty(Restore.Run(workspace.Root, TestWorkspace.References, workspace.Store, (_, _) => reported = true));
        Assert.False(reported);
    }
}
