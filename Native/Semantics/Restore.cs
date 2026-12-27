using System.Collections.Concurrent;

// Downloads everything a workspace needs from outside itself.
internal static class Restore
{
    internal static IReadOnlyDictionary<string, string> Run(
        string root, FrameworkReferences references, PackageStore store, Action<int, int> progress,
        Func<Dependency, Task<Package>>? fetch = null)
    {
        fetch ??= store.Fetch;
        var failures = new ConcurrentDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (!WorkspaceFiles.Enumerate(root, "*.cs").Any()) return failures;

        var requests = new ConcurrentDictionary<Dependency, Lazy<Task<Package?>>>();
        var reasons = new ConcurrentDictionary<Dependency, string>();
        using var slots = new SemaphoreSlim(4);
        var gate = new object();
        int total = 0, finished = 0;

        void Report(int added, int done)
        {
            lock (gate) progress(finished += done, total += added);
        }

        Task<Package?> Request(Dependency dependency) =>
            requests.GetOrAdd(dependency, _ => new Lazy<Task<Package?>>(async () =>
            {
                Report(1, 0);
                await slots.WaitAsync().ConfigureAwait(false);
                try
                {
                    return await fetch(dependency).ConfigureAwait(false);
                }
                catch (Exception error)
                {
                    reasons[dependency] = error is PackageException ? error.Message : "It could not be saved on this iPad.";
                    return null;
                }
                finally
                {
                    slots.Release();
                    Report(0, 1);
                }
            })).Value;

        async Task Runtime(bool aspNet)
        {
            var dependency = PackageStore.Runtime(aspNet);
            // Any copy that is already here will do, so opening offline asks for nothing.
            if (store.Installed(dependency) == null && await Request(dependency).ConfigureAwait(false) == null)
                failures[aspNet ? "ASP.NET Core" : ".NET"] = reasons[dependency];
        }

        async Task Everything()
        {
            var runtime = Runtime(false);
            try
            {
                var closures = new SourceWorkspace(root, references, store).Closures();
                var usesAspNet = closures.Any(closure => closure.Any(project => project.UsesAspNet));
                foreach (var closure in closures)
                {
                    var framework = closure[0].Framework;
                    var (packages, missing) = await PackageStore.Resolve(
                        SourceWorkspace.DirectPackages(closure), framework, Request).ConfigureAwait(false);
                    foreach (var dependency in missing) failures[dependency.Id] = reasons[dependency];
                    usesAspNet |= packages.Any(package => package.UsesAspNet(framework));
                }
                // A workspace with loose files may use ASP.NET Core without saying so.
                if (usesAspNet || closures.Count == 0) await Runtime(true).ConfigureAwait(false);
            }
            finally
            {
                // It reports progress until it is done, and the app stops listening when this returns.
                await runtime.ConfigureAwait(false);
            }
        }

        try
        {
            Everything().GetAwaiter().GetResult();
        }
        catch (Exception)
        {
            failures["Packages"] = "A project file could not be read.";
        }
        return failures;
    }
}
