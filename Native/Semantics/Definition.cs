// Where a name is declared. The path is relative to the workspace, or absolute for external code.
internal sealed record Definition(string Path, int Offset, ExternalDocument? External = null);

// A lookup that cannot succeed, for a reason worth showing to the person reading.
internal sealed class LookupException(string message) : Exception(message);
