// What the person has allowed, passed in by the app for each lookup. Ask means the app has not asked yet.
internal enum Decompiling
{
    Never = 0,
    Allowed = 1,
    Ask = 2
}

// Decompiled code would be shown, but the person has not yet agreed to the waiver.
internal sealed class DecompilingNotAsked(string assembly, string version) : Exception("Decompiling has not been allowed.")
{
    internal string Assembly { get; } = assembly;
    internal string Version { get; } = version;
}
