// Only a package that declares an open-source license may be decompiled, whatever the person has agreed to.
public class LicensesTests
{
    [Theory]
    [InlineData("MIT", true)]
    [InlineData("mit", true)]
    [InlineData("MIT OR Apache-2.0", true)]
    [InlineData("(MIT AND BSD-3-Clause)", true)]
    [InlineData("GPL-2.0-only WITH Classpath-exception-2.0", true)]
    [InlineData("LGPL-2.1+", true)]
    [InlineData("MIT OR LicenseRef-Commercial", false)]
    [InlineData("LicenseRef-Proprietary", false)]
    [InlineData("BUSL-1.1", false)]
    [InlineData("", false)]
    [InlineData("AND", false)]
    public void JudgesAnExpression(string expression, bool isOpenSource) =>
        Assert.Equal(isOpenSource, Licenses.IsOpenSource(expression));

    [Theory]
    [InlineData("<license type=\"expression\">MIT</license>", true)]
    [InlineData("<license type=\"file\">MIT</license>", false)]
    [InlineData("<licenseUrl>https://opensource.org/licenses/MIT</licenseUrl>", false)]
    [InlineData("", false)]
    public void ReadsOnlyADeclaredExpression(string license, bool isOpenSource)
    {
        using var workspace = new TestWorkspace();
        workspace.Cache("packages/demo/1.0.0/demo.nuspec", $"<package><metadata><id>demo</id>{license}</metadata></package>");
        var assembly = workspace.Cache("packages/demo/1.0.0/lib/net10.0/demo.dll", "");
        Assert.Equal(isOpenSource, Licenses.IsOpenSource(assembly, workspace.Store.Cache));
    }

    [Fact]
    public void RefusesAnAssemblyFromOutsideThePackages()
    {
        using var workspace = new TestWorkspace(("lib/Vendor.dll", ""));
        Assert.False(Licenses.IsOpenSource(Path.Combine(workspace.Root, "lib/Vendor.dll"), workspace.Store.Cache));
    }
}
