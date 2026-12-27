using Microsoft.CodeAnalysis;
using Microsoft.CodeAnalysis.CSharp;

public class DeclarationsTests
{
    private const string Source = """
        namespace Other { public class Box { public void Put(int one) { } } }
        namespace Shop
        {
            public class Label { }
            public class Box
            {
                public void Put(int two) { }
                public void Put(ref int three) { }
                public void Put<T>(int four) { }
                public void Put(Tags.Label five) { }
                public void Put(Label six) { }
                public void Put(String seven) { }
                public void Put(Int64? eleven) { }
                public void Put(Int64 eight) { }
                public void Put(object?[] twelve) { }
                public class Lid { public void Put(int nine) { } }
            }
            public class Box<T> { public void Put(int ten) { } }
        }
        namespace Shop.Tags { public class Label { } }
        """;

    private static readonly CSharpCompilation Compilation = CSharpCompilation.Create("Shop",
        [CSharpSyntaxTree.ParseText("using System;\n" + Source)], TestWorkspace.References.Core.Select(path => MetadataReference.CreateFromFile(path)));

    // Each method is told from the others by the name of its parameter.
    private static IEnumerable<IMethodSymbol> Methods() =>
        new[] { "Other.Box", "Shop.Box", "Shop.Box`1", "Shop.Box+Lid" }
            .SelectMany(type => Compilation.GetTypeByMetadataName(type)!.GetMembers("Put")).Cast<IMethodSymbol>();

    [Fact]
    public void FindsTheOverloadThatIsMeant()
    {
        Assert.Equal(12, Methods().Count());
        foreach (var method in Methods())
        {
            var found = Declarations.Find(Source, method);
            Assert.NotNull(found);
            Assert.EndsWith($" {method.Parameters[0].Name}", Source[found.Value..Source.IndexOf(')', found.Value)]);
        }
    }

    [Fact]
    public void AFileWithOnlyOtherOverloadsDoesNotDeclareIt()
    {
        const string part = "namespace Shop; public partial class Box { public void Put(int two) { } }";
        Assert.NotNull(Declarations.Find(part, Methods().Single(method => method.Parameters[0].Name == "two")));
        Assert.Null(Declarations.Find(part, Methods().Single(method => method.Parameters[0].Name == "three")));
        Assert.Null(Declarations.Find(part, Methods().Single(method => method.Parameters[0].Name == "four")));
        Assert.Null(Declarations.Find(part, Methods().Single(method => method.Parameters[0].Name == "one")));
    }
}
