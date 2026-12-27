public class DefinitionTests
{
    private const string Project = "<Project Sdk=\"Microsoft.NET.Sdk\"><PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup></Project>";

    [Fact]
    public void ResolvesTheOverloadThatIsCalled()
    {
        using var workspace = new TestWorkspace(("App.csproj", Project), ("App.cs", """
            class App
            {
                void Run() { Show(1); Show("a"); }
                void Show(int value) { }
                void Show(string value) { }
            }
            """));
        Assert.Equal(4, workspace.LineOf(workspace.Follow("App.cs", "Show(1)", "Show")!));
        Assert.Equal(5, workspace.LineOf(workspace.Follow("App.cs", "Show(\"a\")", "Show")!));
    }

    [Fact]
    public void FollowsAReferenceIntoAnotherProject()
    {
        using var workspace = new TestWorkspace(
            ("Core/Core.csproj", Project), ("Core/Store.cs", "namespace Core;\npublic class Store { public void Save() { } }"),
            ("App/App.csproj", """
                <Project Sdk="Microsoft.NET.Sdk">
                  <PropertyGroup><TargetFramework>net10.0</TargetFramework></PropertyGroup>
                  <ItemGroup><ProjectReference Include="..\core\Core.csproj" /></ItemGroup>
                </Project>
                """),
            ("App/App.cs", "class App { void Run(Core.Store store) => store.Save(); }"));
        // The reference disagrees with the folder about letter case, as projects written on Windows do.
        var definition = workspace.Follow("App/App.cs", "store.Save", "Save");
        Assert.Equal(Path.Combine("Core", "Store.cs"), definition!.Path);
    }

    [Fact]
    public void AProjectThatCannotBeReadDoesNotStopTheOthers()
    {
        using var workspace = new TestWorkspace(
            ("Broken/Broken.csproj", "<Project><PropertyGroup>"), ("App/App.csproj", Project),
            ("App/App.cs", "class App { App Self() => new App(); }"));
        Assert.Equal(Path.Combine("App", "App.cs"), workspace.Follow("App/App.cs", "new App", "App")!.Path);
    }

    [Fact]
    public void ExplainsANameThatCannotBeResolved()
    {
        using var workspace = new TestWorkspace(("App.csproj", Project), ("App.cs", "class App { Missing field; }"));
        Assert.Throws<LookupException>(() => workspace.Follow("App.cs", "Missing", "Missing"));
    }

    [Fact]
    public void ExplainsAFileThatTwoProjectsShare()
    {
        using var workspace = new TestWorkspace(
            ("One.csproj", Project), ("Two.csproj", Project), ("App.cs", "class App { App self; }"));
        var error = Assert.Throws<LookupException>(() => workspace.Follow("App.cs", "App self", "App"));
        Assert.Contains("ambiguous", error.Message);
    }

    [Fact]
    public void ShowsSignaturesWhenDecompilingIsNotAllowed()
    {
        using var workspace = new TestWorkspace(("App.csproj", Project), ("App.cs", "class App { System.Text.StringBuilder text; }"));
        var definition = workspace.Follow("App.cs", "StringBuilder", "StringBuilder")!;
        Assert.Equal(DocumentKind.Signatures, definition.External!.Kind);
        Assert.StartsWith(workspace.Store.Cache, definition.Path);
        var text = File.ReadAllText(definition.Path);
        Assert.Contains("public sealed class StringBuilder", text);
        Assert.Equal("StringBuilder", text.Substring(definition.Offset, "StringBuilder".Length));

        // A reference inside the external file can be followed in turn.
        var offset = text.IndexOf("CultureInfo", StringComparison.Ordinal);
        if (offset < 0) offset = text.IndexOf("IFormatProvider", StringComparison.Ordinal);
        var next = ExternalSource.Follow(definition.Path, offset, workspace.Root, TestWorkspace.References, workspace.Store, Decompiling.Never);
        Assert.NotNull(next!.External);
    }
}
