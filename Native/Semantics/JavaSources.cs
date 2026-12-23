using System.IO.Compression;
using System.Runtime.InteropServices;

internal static class JavaSources
{
    // Only regular Java text files are materialized in a new, private staging directory.
    [UnmanagedCallersOnly(EntryPoint = "reader_java_sources")]
    internal static int Extract(nint archive, nint directory)
    {
        try
        {
            using var jar = ZipFile.OpenRead(Marshal.PtrToStringUTF8(archive)!);
            var root = Path.GetFullPath(Marshal.PtrToStringUTF8(directory)!) + "/";
            if (jar.Entries.Count > 20000) return 0;
            long remaining = 128 * 1024 * 1024;
            int count = 0;
            var buffer = new byte[65536];
            foreach (var entry in jar.Entries)
            {
                if (!entry.FullName.EndsWith(".java", StringComparison.Ordinal)) continue;
                var path = Path.GetFullPath(entry.FullName, root);
                if (!path.StartsWith(root, StringComparison.Ordinal) || entry.Length > 4 * 1024 * 1024) return 0;
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                using var source = entry.Open();
                using var target = new FileStream(path, FileMode.CreateNew, FileAccess.Write);
                int n;
                while ((n = source.Read(buffer)) > 0)
                {
                    remaining -= n;
                    if (remaining < 0 || target.Position + n > entry.Length) return 0;
                    target.Write(buffer, 0, n);
                }
                if (target.Position != entry.Length) return 0;
                count++;
            }
            return count;
        }
        catch (Exception) { return 0; }
    }
}
