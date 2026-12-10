using System.IO.Compression;
using System.Reflection.Metadata;
using System.Reflection.Metadata.Ecma335;
using System.Reflection.PortableExecutable;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.CodeAnalysis;

// Finds the files an assembly was built from, using the debugging symbols its author published.
internal static class SourceLink
{
    private static readonly Guid SourceLinkKind = new("CC110556-A091-4D38-9FEC-25AB9A351A6A");
    private static readonly Guid EmbeddedSourceKind = new("0E8A571B-6926-466E-B4AD-8AB04611F5FE");
    private static readonly Guid TypeDocumentsKind = new("932E74BC-DBA9-4478-8D46-0F32A7BAB3D3");
    private static readonly string[] SymbolServers =
        ["https://msdl.microsoft.com/download/symbols", "https://symbols.nuget.org/download/symbols"];

    // Likely files for a member, best guess first. Each is downloaded only when asked for, and has no
    // text when it can't be had.
    internal static IEnumerable<(string Name, string? Text)> Files(
        string assembly, INamedTypeSymbol type, ISymbol member, string cache)
    {
        using var image = new PEReader(File.OpenRead(assembly));
        using var symbols = Open(image, assembly, cache);
        if (symbols == null) yield break;
        var code = image.GetMetadataReader();
        var debug = symbols.GetMetadataReader();
        var map = Mapping(debug);

        foreach (var handle in Documents(code, debug, type, member).Distinct().Take(8))
        {
            var path = debug.GetString(debug.GetDocument(handle).Name);
            yield return (path.Replace('\\', '/').Split('/')[^1], Embedded(debug, handle) ?? Download(map, path, cache));
        }
    }

    private static MetadataReaderProvider? Open(PEReader image, string assembly, string cache)
    {
        if (image.TryOpenAssociatedPortablePdb(assembly,
                path => File.Exists(path) ? File.OpenRead(path) : null, out var provider, out _))
            return provider;

        var entries = image.ReadDebugDirectory();
        var entry = entries.FirstOrDefault(candidate => candidate.IsPortableCodeView);
        if (!entry.IsPortableCodeView) return null;
        var data = image.ReadCodeViewDebugDirectoryData(entry);
        var name = data.Path.Replace('\\', '/').Split('/')[^1];
        if (name.Length == 0 || name.StartsWith('.')) return null;
        var key = $"{data.Guid:N}FFFFFFFF";
        var saved = Path.Combine(cache, "symbols", key, name);

        if (!File.Exists(saved))
        {
            string? checksum = null;
            foreach (var item in entries.Where(item => item.Type == DebugDirectoryEntryType.PdbChecksum))
            {
                var value = image.ReadPdbChecksumDebugDirectoryData(item);
                checksum = $"{value.AlgorithmName}:{Convert.ToHexString(value.Checksum.AsSpan()).ToLowerInvariant()}";
                break;
            }
            foreach (var server in SymbolServers)
            {
                var file = Uri.EscapeDataString(name.ToLowerInvariant());
                if (Request($"{server}/{file}/{key}/{file}", TimeSpan.FromSeconds(30), checksum) is not { } bytes) continue;
                // A portable PDB starts with the metadata signature.
                if (bytes.Length < 4 || BitConverter.ToUInt32(bytes) != 0x424A5342) continue;
                Downloads.Save(saved, bytes);
                break;
            }
        }
        return File.Exists(saved) ? MetadataReaderProvider.FromPortablePdbStream(File.OpenRead(saved)) : null;
    }

    private static IEnumerable<DocumentHandle> Documents(
        MetadataReader code, MetadataReader debug, INamedTypeSymbol type, ISymbol member)
    {
        // Where the member's own code is.
        IEnumerable<ISymbol?> methods = member switch
        {
            IMethodSymbol method => [method],
            IPropertySymbol property => [property.GetMethod, property.SetMethod],
            IEventSymbol happening => [happening.AddMethod, happening.RemoveMethod],
            _ => []
        };
        foreach (var method in methods)
            if (method != null && Row(method.MetadataToken, TableIndex.MethodDef) is { } row)
                foreach (var document in Documents(debug, MetadataTokens.MethodDefinitionHandle(row)))
                    yield return document;

        // Otherwise anywhere the type is written, starting with the file named after it and ending with
        // generated ones.
        for (var current = type; current != null; current = current.ContainingType)
        {
            if (Row(current.MetadataToken, TableIndex.TypeDef) is not { } row) continue;
            var handle = MetadataTokens.TypeDefinitionHandle(row);
            var found = TypeDocuments(code, debug, handle).Distinct().ToList();
            var name = current.Name;
            foreach (var document in found.OrderBy(document =>
            {
                var file = debug.GetString(debug.GetDocument(document).Name).Replace('\\', '/').Split('/')[^1];
                return file.EndsWith(".g.cs", StringComparison.OrdinalIgnoreCase) ? 3
                    : file.Equals(name + ".cs", StringComparison.OrdinalIgnoreCase) ? 0
                    : file.StartsWith(name + ".", StringComparison.OrdinalIgnoreCase) ? 1 : 2;
            }))
                yield return document;
        }
    }

    private static int? Row(int token, TableIndex table) =>
        token >>> 24 == (int)table && (token & 0xFFFFFF) != 0 ? token & 0xFFFFFF : null;

    private static IEnumerable<DocumentHandle> Documents(MetadataReader debug, MethodDefinitionHandle method)
    {
        if (MetadataTokens.GetRowNumber(method) > debug.MethodDebugInformation.Count) yield break;
        foreach (var point in debug.GetMethodDebugInformation(method.ToDebugInformationHandle()).GetSequencePoints())
            if (!point.IsHidden && !point.Document.IsNil)
            {
                yield return point.Document;
                yield break;
            }
    }

    private static IEnumerable<DocumentHandle> TypeDocuments(
        MetadataReader code, MetadataReader debug, TypeDefinitionHandle type)
    {
        // Types without any method bodies, such as interfaces and enums, record their files here.
        foreach (var handle in debug.GetCustomDebugInformation(type))
        {
            var information = debug.GetCustomDebugInformation(handle);
            if (debug.GetGuid(information.Kind) != TypeDocumentsKind) continue;
            var blob = debug.GetBlobReader(information.Value);
            while (blob.RemainingBytes > 0)
                yield return MetadataTokens.DocumentHandle(blob.ReadCompressedInteger());
        }
        var definition = code.GetTypeDefinition(type);
        foreach (var method in definition.GetMethods())
            foreach (var document in Documents(debug, method))
                yield return document;
        foreach (var nested in definition.GetNestedTypes())
            foreach (var document in TypeDocuments(code, debug, nested))
                yield return document;
    }

    private static string? Embedded(MetadataReader debug, DocumentHandle document)
    {
        foreach (var handle in debug.GetCustomDebugInformation(document))
        {
            var information = debug.GetCustomDebugInformation(handle);
            if (debug.GetGuid(information.Kind) != EmbeddedSourceKind) continue;
            var bytes = debug.GetBlobBytes(information.Value);
            var content = new MemoryStream(bytes, 4, bytes.Length - 4);
            using Stream source = BitConverter.ToInt32(bytes) == 0
                ? content : new DeflateStream(content, CompressionMode.Decompress);
            using var reader = new StreamReader(source, Encoding.UTF8);
            return reader.ReadToEnd();
        }
        return null;
    }

    private static List<(string Pattern, string Url)> Mapping(MetadataReader debug)
    {
        foreach (var handle in debug.GetCustomDebugInformation(EntityHandle.ModuleDefinition))
        {
            var information = debug.GetCustomDebugInformation(handle);
            if (debug.GetGuid(information.Kind) != SourceLinkKind) continue;
            using var json = JsonDocument.Parse(debug.GetBlobBytes(information.Value));
            return json.RootElement.GetProperty("documents").EnumerateObject()
                .Select(entry => (entry.Name, entry.Value.GetString() ?? ""))
                .OrderByDescending(entry => entry.Name.Length)
                .ToList();
        }
        return [];
    }

    private static string? Download(List<(string Pattern, string Url)> map, string path, string cache)
    {
        foreach (var (pattern, url) in map)
        {
            string target;
            if (pattern.EndsWith('*'))
            {
                var prefix = pattern[..^1];
                if (!path.StartsWith(prefix, StringComparison.OrdinalIgnoreCase)) continue;
                var rest = path[prefix.Length..].Replace('\\', '/').Split('/').Select(Uri.EscapeDataString);
                target = url.Replace("*", string.Join('/', rest));
            }
            else if (path.Equals(pattern, StringComparison.OrdinalIgnoreCase)) target = url;
            else continue;

            var saved = Path.Combine(cache, "fetched", Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(target))));
            if (!File.Exists(saved))
            {
                if (Request(target, TimeSpan.FromSeconds(15)) is not { } bytes) return null;
                Downloads.Save(saved, bytes);
            }
            return File.ReadAllText(saved);
        }
        return null;
    }

    // Being offline is ordinary here: the caller shows decompiled code instead.
    private static byte[]? Request(string url, TimeSpan timeout, string? checksum = null)
    {
        try
        {
            return Downloads.Get(url, timeout, checksum);
        }
        catch (Exception error) when (Downloads.IsNetworkFailure(error))
        {
            return null;
        }
    }
}
