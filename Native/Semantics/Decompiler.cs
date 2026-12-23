using System.Reflection.PortableExecutable;
using ICSharpCode.Decompiler;
using ICSharpCode.Decompiler.CSharp;
using ICSharpCode.Decompiler.Metadata;
using ICSharpCode.Decompiler.TypeSystem;
using Microsoft.CodeAnalysis;

// Rebuilds C# from a compiled assembly. Whether that may be done is decided before it is asked to.
internal static class Decompiler
{
    // An author can mark an assembly so that tools leave it alone. Visual Studio honors it, and so does this.
    internal static bool OptsOut(IAssemblySymbol assembly) =>
        assembly.GetAttributes().Concat(assembly.Modules.SelectMany(module => module.GetAttributes()))
            .Any(attribute => attribute.AttributeClass?.ToDisplayString() == "System.Runtime.CompilerServices.SuppressIldasmAttribute");

    internal static string? Decompile(string assembly, IReadOnlyList<string> implementation, string type)
    {
        try
        {
            var decompiler = new CSharpDecompiler(assembly, new Downloaded(implementation),
                new DecompilerSettings { ThrowOnAssemblyResolveErrors = false });
            return decompiler.DecompileTypeAsString(new FullTypeName(type));
        }
        catch (Exception)
        {
            return null;
        }
    }

    // Gives the decompiler the assemblies that were downloaded. Its own resolver searches the disk for an
    // installed .NET, which there isn't on an iPad and which throws in the simulator.
    private sealed class Downloaded(IReadOnlyList<string> paths) : IAssemblyResolver
    {
        private readonly ILookup<string, string> byName =
            paths.ToLookup(path => Path.GetFileNameWithoutExtension(path), StringComparer.OrdinalIgnoreCase);

        public MetadataFile? Resolve(IAssemblyReference reference) =>
            byName[reference.Name].FirstOrDefault() is { } path ? new PEFile(path, PEStreamOptions.PrefetchMetadata) : null;

        public MetadataFile? ResolveModule(MetadataFile mainModule, string moduleName) => null;

        public Task<MetadataFile?> ResolveAsync(IAssemblyReference reference) => Task.FromResult(Resolve(reference));

        public Task<MetadataFile?> ResolveModuleAsync(MetadataFile mainModule, string moduleName) =>
            Task.FromResult<MetadataFile?>(null);

        // The list of assemblies never changes, so there is nothing to hold still.
        public IDisposable BeginSnapshot() => Stream.Null;
    }
}
