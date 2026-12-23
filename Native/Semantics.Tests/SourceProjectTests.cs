using NuGet.Versioning;

public class SourceProjectTests
{
    private static SourceProject Read(TestWorkspace workspace, string path) =>
        SourceProject.TryRead(Path.Combine(workspace.Root, path), workspace.Root)!;

    [Fact]
    public void ReadsVersionsFromCentralManagement()
    {
        using var workspace = new TestWorkspace(
            ("Directory.Packages.props", """
                <Project><ItemGroup><PackageVersion Include="Serilog" Version="4.0.0" /></ItemGroup></Project>
                """),
            ("App/App.csproj", """
                <Project Sdk="Microsoft.NET.Sdk"><ItemGroup>
                  <PackageReference Include="Serilog" />
                  <PackageReference Include="Dapper" Version="2.1.0" />
                </ItemGroup></Project>
                """));
        var packages = Read(workspace, "App/App.csproj").Packages.ToDictionary(package => package.Id, package => package.Range);
        Assert.Equal(new NuGetVersion("4.0.0"), packages["Serilog"].MinVersion);
        Assert.Equal(new NuGetVersion("2.1.0"), packages["Dapper"].MinVersion);
    }

    [Fact]
    public void AppliesConditionsForTheChosenFramework()
    {
        using var workspace = new TestWorkspace(("App.csproj", """
            <Project Sdk="Microsoft.NET.Sdk">
              <PropertyGroup><TargetFrameworks>net8.0;netstandard2.0</TargetFrameworks></PropertyGroup>
              <PropertyGroup Condition="'$(TargetFramework)' == 'net8.0'"><DefineConstants>MODERN</DefineConstants></PropertyGroup>
              <PropertyGroup Condition="'$(TargetFramework)' != 'net8.0'"><DefineConstants>OLD</DefineConstants></PropertyGroup>
            </Project>
            """));
        var defines = Read(workspace, "App.csproj").Defines.ToList();
        Assert.Contains("MODERN", defines);
        Assert.DoesNotContain("OLD", defines);
        Assert.Contains("NET8_0_OR_GREATER", defines);
        Assert.DoesNotContain("NET9_0_OR_GREATER", defines);
    }

    [Fact]
    public void ContainsWhatTheSdkAndItsItemsInclude()
    {
        using var workspace = new TestWorkspace(("App/App.csproj", """
            <Project Sdk="Microsoft.NET.Sdk"><ItemGroup>
              <Compile Include="..\Shared\**\*.cs" /><Compile Remove="Old\**" />
            </ItemGroup></Project>
            """));
        var project = Read(workspace, "App/App.csproj");
        bool Contains(string path) => project.Contains(Path.Combine(workspace.Root, path));
        Assert.True(Contains("App/Program.cs"));
        Assert.True(Contains("Shared/Deep/Helper.cs"));
        Assert.False(Contains("App/Old/Legacy.cs"));
        Assert.False(Contains("App/obj/Generated.cs"));
        Assert.False(Contains("Other/Program.cs"));
    }

    [Fact]
    public void NeverImportsAFileFromOutsideTheWorkspace()
    {
        using var workspace = new TestWorkspace(("App/App.csproj", """
            <Project Sdk="Microsoft.NET.Sdk"><Import Project="..\..\outside.props" /></Project>
            """));
        File.WriteAllText(Path.Combine(workspace.Root, "..", "outside.props"),
            "<Project><PropertyGroup><AssemblyName>Leaked</AssemblyName></PropertyGroup></Project>");
        Assert.Equal("App", Read(workspace, "App/App.csproj").AssemblyName);
    }

    [Fact]
    public void WorkspaceFilesAreNotReachedThroughLinks()
    {
        using var workspace = new TestWorkspace(("real/A.cs", ""), ("bin/B.cs", ""));
        Directory.CreateSymbolicLink(Path.Combine(workspace.Root, "link"), Path.Combine(workspace.Root, "real"));
        Assert.Equal([Path.Combine(workspace.Root, "real", "A.cs")], WorkspaceFiles.Enumerate(workspace.Root, "*.cs"));
        Assert.False(WorkspaceFiles.Contains(workspace.Root, Path.Combine(workspace.Root, "link", "A.cs")));
        Assert.True(WorkspaceFiles.Contains(workspace.Root, Path.Combine(workspace.Root, "real", "A.cs")));
    }
}
