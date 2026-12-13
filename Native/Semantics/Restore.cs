using System.Collections.Concurrent;

// Downloads everything a workspace needs from outside itself.
internal static class Restore
{
    internal static IReadOnlyDictionary<string, string> Run(
        string root, string referenceDirectory, PackageStore store, Action<int, int> progress)
    {
        var failures = new ConcurrentDictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (!SourceWorkspace.EnumerateSource(root, "*.cs").Any()) return failures;

        var requests = new ConcurrentDictionary<string, Lazy<Task<Package?>>>(StringComparer.OrdinalIgnoreCase);
        using var slots = new SemaphoreSlim(4);
        var gate = new object();
        int total = 0, finished = 0;

        void Report(int added, int done)
        {
            lock (gate) progress(finished += done, total += added);
        }

        Task<Package?> Request(string name, Dependency dependency, Func<Task<Package>> fetch) =>
            requests.GetOrAdd($"{dependency.Id}/{dependency.Range}", _ => new Lazy<Task<Package?>>(async () =>
            {
                Report(1, 0);
                await slots.WaitAsync().ConfigureAwait(false);
                try
                {
                    return await fetch().ConfigureAwait(false);
                }
                catch (Exception error)
                {
                    failures[name] = error is PackageException ? error.Message : "It could not be saved on this iPad.";
                    return null;
                }
                finally
                {
                    slots.Release();
                    Report(0, 1);
                }
            })).Value;

        Task<Package?> Runtime(bool aspNet)
        {
            var dependency = PackageStore.Runtime(aspNet);
            // Any copy that is already here will do, so opening offline asks for nothing.
            if (store.Installed(dependency) is { } installed) return Task.FromResult<Package?>(installed);
            return Request(aspNet ? "ASP.NET Core" : ".NET", dependency, () => store.Fetch(dependency));
        }

        async Task Everything()
        {
            var runtime = Runtime(false);
            var closures = new SourceWorkspace(root, referenceDirectory, store).Closures();
            var usesAspNet = closures.Any(closure => closure.Any(project => project.UsesAspNet));
            foreach (var closure in closures)
            {
                var framework = closure[0].Framework;
                var packages = await PackageStore.Resolve(SourceWorkspace.DirectPackages(closure), framework,
                    dependency => Request(dependency.Id, dependency, () => store.Fetch(dependency))).ConfigureAwait(false);
                usesAspNet |= packages.Any(package => package.UsesAspNet(framework));
            }
            // A workspace with loose files may use ASP.NET Core without saying so.
            if (usesAspNet || closures.Count == 0) await Runtime(true).ConfigureAwait(false);
            await runtime.ConfigureAwait(false);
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
