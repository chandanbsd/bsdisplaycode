using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

// The functions the app calls, declared in ReaderBridge.h. An exception cannot cross into the app, so each one turns
// every failure into an answer.
internal static class Exports
{
    [UnmanagedCallersOnly(EntryPoint = "reader_highlight")]
    internal static nint Highlight(nint source)
    {
        try
        {
            var text = Read(source);
            return Json(writer => Highlighter.Write(writer, text));
        }
        catch (Exception)
        {
            return Marshal.StringToCoTaskMemUTF8("[]");
        }
    }

    [UnmanagedCallersOnly(EntryPoint = "reader_resolve")]
    internal static nint Resolve(nint root, nint file, nint framework, nint cache, int offset, int decompile)
    {
        try
        {
            var store = new PackageStore(Path.GetFullPath(Read(cache)));
            var path = Path.GetFullPath(Read(file));
            var references = FrameworkReferences.In(Read(framework));
            // Anything unexpected is read as the most careful answer.
            var decompiling = Enum.IsDefined((Decompiling)decompile) ? (Decompiling)decompile : Decompiling.Never;
            var definition = ExternalSource.Holds(path, store)
                ? ExternalSource.Follow(path, offset, Path.GetFullPath(Read(root)), references, store, decompiling)
                : new SourceWorkspace(Read(root), references, store).FindDefinition(path, offset, decompiling);
            return Json(writer => Write(writer, definition));
        }
        catch (DecompilingNotAsked ask)
        {
            return Json(writer =>
            {
                writer.WriteStartObject();
                writer.WriteStartObject("waiver");
                writer.WriteString("assembly", ask.Assembly);
                writer.WriteString("version", ask.Version);
                writer.WriteEndObject();
                writer.WriteEndObject();
            });
        }
        catch (LookupException error)
        {
            return Message(error.Message);
        }
        catch (Exception)
        {
            return Message("The project's source or reference information could not be read.");
        }
    }

    // Blocks until every download has finished or failed. Progress arrives on other threads.
    [UnmanagedCallersOnly(EntryPoint = "reader_restore")]
    internal static unsafe nint RestorePackages(
        nint root, nint framework, nint cache, delegate* unmanaged<nint, int, int, void> progress, nint context)
    {
        try
        {
            var report = (nint)progress;
            var failures = Restore.Run(
                Read(root), FrameworkReferences.In(Read(framework)), new PackageStore(Path.GetFullPath(Read(cache))),
                (finished, total) => ((delegate* unmanaged<nint, int, int, void>)report)(context, finished, total));
            return Json(writer =>
            {
                writer.WriteStartArray();
                foreach (var (name, reason) in failures.OrderBy(failure => failure.Key, StringComparer.OrdinalIgnoreCase))
                {
                    writer.WriteStartObject();
                    writer.WriteString("name", name);
                    writer.WriteString("reason", reason);
                    writer.WriteEndObject();
                }
                writer.WriteEndArray();
            });
        }
        catch (Exception)
        {
            return Marshal.StringToCoTaskMemUTF8("""[{"name":"Packages","reason":"They could not be downloaded."}]""");
        }
    }

    [UnmanagedCallersOnly(EntryPoint = "reader_free")]
    internal static void Free(nint buffer) => Marshal.FreeCoTaskMem(buffer);

    private static string Read(nint value) => Marshal.PtrToStringUTF8(value) ?? "";

    private static void Write(Utf8JsonWriter writer, Definition? definition)
    {
        writer.WriteStartObject();
        if (definition != null)
        {
            writer.WriteString("path", definition.Path);
            writer.WriteNumber("offset", definition.Offset);
            if (definition.External is { } external)
            {
                writer.WriteStartObject("external");
                external.WriteProperties(writer);
                writer.WriteEndObject();
            }
        }
        writer.WriteEndObject();
    }

    private static nint Message(string message) => Json(writer =>
    {
        writer.WriteStartObject();
        writer.WriteString("message", message);
        writer.WriteEndObject();
    });

    private static nint Json(Action<Utf8JsonWriter> write)
    {
        using var stream = new MemoryStream();
        using (var writer = new Utf8JsonWriter(stream)) write(writer);
        return Marshal.StringToCoTaskMemUTF8(Encoding.UTF8.GetString(stream.ToArray()));
    }
}
