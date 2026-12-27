using System.Reflection.Metadata;
using System.Security.Cryptography;
using System.Text;
using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;

public class ExternalSourceTests
{
    private static readonly Guid Sha1 = new("FF1816EC-AA5E-4D10-87F7-6F4963833460");
    private static readonly Guid Sha256 = new("8829D00F-11B8-4213-878B-770E8597AC16");

    // Library.Page shows the same signatures whichever version of Parts it is opened with.
    [Fact]
    public void TheSamePageKeepsTheReferencesOfEachProject()
    {
        using var workspace = new TestWorkspace();
        var core = TestWorkspace.References.Core;
        string Parts(string folder, string member) => Compile(folder, "Parts", $"public class Part {{ public void {member}() {{ }} }}", core);
        var one = Parts(Path.Combine(workspace.Store.Cache, "packages/parts/1.0.0"), "One");
        var two = Parts(Path.Combine(workspace.Store.Cache, "packages/parts/2.0.0"), "Two");
        var own = Parts(Path.Combine(workspace.Root, "libs"), "Own");
        var library = Compile(Path.Combine(workspace.Store.Cache, "packages/library/1.0.0"), "Library",
            "public class Page { public Part Part() => null; }", [.. core, one]);
        var page = Reference([.. core, one, library]).GetTypeByMetadataName("Page")!;

        Definition Open(string parts) =>
            ExternalSource.Open(page, [.. core, library, parts], workspace.Root, workspace.Store, Decompiling.Never);
        string FollowPart(Definition definition)
        {
            var text = File.ReadAllText(definition.Path);
            var next = ExternalSource.Follow(definition.Path, text.IndexOf("Part Part", StringComparison.Ordinal),
                workspace.Root, TestWorkspace.References, workspace.Store, Decompiling.Never)!;
            return File.ReadAllText(next.Path);
        }

        var pages = new[] { one, two, own }.Select(Open).ToList();
        Assert.Single(pages.Select(definition => File.ReadAllText(definition.Path)).Distinct());
        Assert.Contains("One()", FollowPart(pages[0]));
        Assert.Contains("Two()", FollowPart(pages[1]));
        Assert.Contains("Own()", FollowPart(pages[2]));
    }

    [Fact]
    public void SourceIsComparedWithWhatWasCompiled()
    {
        var committed = "class A\n{\n}\n"u8.ToArray();
        var onWindows = "class A\r\n{\r\n}\r\n"u8.ToArray();
        Assert.True(SourceLink.Matches(committed, Sha256, SHA256.HashData(committed)));
        Assert.True(SourceLink.Matches(committed, Sha1, SHA1.HashData(committed)));
        Assert.True(SourceLink.Matches(committed, Sha256, SHA256.HashData(onWindows)));
        Assert.True(SourceLink.Matches(onWindows, Sha256, SHA256.HashData(committed)));
        Assert.False(SourceLink.Matches("class B\n{\n}\n"u8.ToArray(), Sha256, SHA256.HashData(committed)));
        // Without a hash there is nothing to compare with.
        Assert.True(SourceLink.Matches(committed, Guid.Empty, []));
    }

    [Fact]
    public void SymbolsOfAnotherBuildAreRefused()
    {
        var bytes = File.ReadAllBytes(Path.ChangeExtension(typeof(ExternalSourceTests).Assembly.Location, ".pdb"));
        using var symbols = MetadataReaderProvider.FromPortablePdbStream(new MemoryStream(bytes));
        var id = new BlobContentId(symbols.GetMetadataReader().DebugMetadataHeader!.Id);
        using var same = SourceLink.Symbols(new MemoryStream(bytes), id);
        Assert.NotNull(same);
        Assert.Null(SourceLink.Symbols(new MemoryStream(bytes), new BlobContentId(Guid.NewGuid(), id.Stamp)));
        Assert.Null(SourceLink.Symbols(new MemoryStream(Encoding.UTF8.GetBytes("<html>Not found</html>")), id));
    }

    private static CSharpCompilation Reference(IEnumerable<string> assemblies, string name = "App", params string[] sources) =>
        CSharpCompilation.Create(name, sources.Select(source => CSharpSyntaxTree.ParseText(source)),
            assemblies.Select(path => MetadataReference.CreateFromFile(path)),
            new CSharpCompilationOptions(OutputKind.DynamicallyLinkedLibrary));

    private static string Compile(string folder, string name, string source, IEnumerable<string> references)
    {
        var path = Path.Combine(Directory.CreateDirectory(folder).FullName, name + ".dll");
        var result = Reference(references, name, source).Emit(path);
        Assert.True(result.Success, string.Join('\n', result.Diagnostics));
        return path;
    }
}
