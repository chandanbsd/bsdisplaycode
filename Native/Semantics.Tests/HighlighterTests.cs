using System.Text;
using System.Text.Json;

public class HighlighterTests
{
    private static List<(string Text, string Role, bool IsLink)> Highlight(string source)
    {
        using var stream = new MemoryStream();
        using (var writer = new Utf8JsonWriter(stream)) Highlighter.Write(writer, source);
        using var json = JsonDocument.Parse(Encoding.UTF8.GetString(stream.ToArray()));
        return json.RootElement.EnumerateArray().Select(span => (
            source.Substring(span.GetProperty("offset").GetInt32(), span.GetProperty("length").GetInt32()),
            span.GetProperty("role").GetString()!, span.TryGetProperty("isLink", out var link) && link.GetBoolean())).ToList();
    }

    [Fact]
    public void GivesEachTokenItsRole()
    {
        var spans = Highlight("// é note\nclass Order { int Total(Item item) { if (item == null) return 0; return item.Price(\"x\"); } }");
        Assert.Contains(("// é note", "comment", false), spans);
        Assert.Contains(("class", "keyword", false), spans);
        Assert.Contains(("Order", "type", false), spans);
        Assert.Contains(("Total", "method", false), spans);
        Assert.Contains(("Item", "type", true), spans);
        Assert.Contains(("if", "controlKeyword", false), spans);
        Assert.Contains(("0", "number", false), spans);
        Assert.Contains(("Price", "method", true), spans);
        Assert.Contains(("\"x\"", "string", false), spans);
    }

    // The app decodes a role it does not know as a failure of the whole page, so the names have to match SyntaxRole.
    [Fact]
    public void UsesOnlyRolesTheAppKnows()
    {
        string[] known = ["keyword", "controlKeyword", "directive", "string", "number", "comment", "type", "method", "identifier", "text"];
        var spans = Highlight("#if DEBUG\nusing System;\n#endif\nnamespace A.B { [Obsolete] record R<T>(T X) where T : notnull { string S => $\"a{X}\"; } }");
        Assert.All(spans, span => Assert.Contains(span.Role, known));
    }

    [Fact]
    public void ColorsADocumentationCommentFromItsFirstSlash() =>
        Assert.Equal(("/// <summary>A</summary>\n", "comment", false), Highlight("/// <summary>A</summary>\nclass A { }")[0]);

    [Fact]
    public void AcceptsBrokenSource() => Assert.NotEmpty(Highlight("class { void ( \"unterminated"));
}
