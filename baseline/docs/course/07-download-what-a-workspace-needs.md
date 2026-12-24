# Download what a workspace needs
covers: downloading the .NET packs and NuGet packages a C# workspace depends on, from opening it to the status list and retry

## The flow

```mermaid
flowchart LR
    Open[A session starts] --> Start[downloadPackages]
    Pull[Pull with no new commit] --> Start
    Retry[Try Again] --> Start
    Start --> Bridge[reader_restore on its own thread]
    Bridge --> Projects[Read projects]
    Projects --> Fetch[Fetch packs and packages]
    Fetch --> Cache[(Packages folder)]
    Fetch --> Progress[Progress capsule]
    Fetch --> Failed[List of failures]
```

Reading does not wait for this. Later lookups use what is on disk and never contact nuget.org themselves. [Architecture flow](../architecture/README.md#download-what-a-c-workspace-depends-on)

## Walkthrough

1. The session keeps the status in an enum whose cases carry values. The status bar switches over it. A second request is ignored while one runs:

   ```swift
   func downloadPackages() {
       if case .downloading = packages { return }
       packages = .downloading(finished: 0, total: 0)
   ```

   [Workspace session](../../../App/Model/WorkspaceSession.swift), [status bar](../../../App/Views/StatusBar.swift)
2. A C function pointer cannot carry Swift values along. `Unmanaged` turns the progress object into a plain pointer, which C# passes back with every call, and keeps the object alive until the end.

   ```swift
   let context = Unmanaged.passRetained(ProgressReport(progress))
   defer { context.release() }
   ```

   Progress arrives on other threads and can be late, so the session ignores a step back. [C# analyzer](../../../App/Services/CSharpAnalyzer.swift)
3. In C#, `delegate* unmanaged` is that function pointer:

   ```csharp
   [UnmanagedCallersOnly(EntryPoint = "reader_restore")]
   internal static unsafe nint RestorePackages(
       nint root, nint framework, nint cache, delegate* unmanaged<nint, int, int, void> progress, nint context)
   ```

   [Exports](../../../Native/Semantics/Exports.cs)
4. `Restore.Run` ends at once when there are no C# files. Otherwise it asks for the .NET *runtime pack*, the package with the compiled code of .NET, and for the packages of every project and the projects it references. It adds the ASP.NET Core pack when something uses it, or when there are loose files and no project. [Restore](../../../Native/Semantics/Restore.cs)
5. Several projects can want the same package. A `ConcurrentDictionary` of `Lazy<Task>` starts each request once, and a `SemaphoreSlim` lets four run at a time. A `Task` is C#'s handle on work that finishes later.

   ```csharp
   requests.GetOrAdd($"{dependency.Id}/{dependency.Range}", _ => new Lazy<Task<Package?>>(async () =>
   ```

6. `PackageStore` picks the version NuGet would pick and follows each package's own dependencies. What a project names itself wins, and otherwise the highest request does:

   ```csharp
   if (chosen.TryGetValue(package.Id, out var existing) && existing.Version >= package.Version) continue;
   chosen[package.Id] = package;
   pending.AddRange(package.Dependencies(framework).Where(dependency => !pinned.Contains(dependency.Id)));
   ```

   A package is a ZIP file. Only its manifest, DLLs and symbols are unpacked, into `partial/` first and then moved. [Package store](../../../Native/Semantics/PackageStore.cs)
7. Each failure has a name and a reason. The capsule shows how many there are, and tapping it lists them with **Try Again**.

## Alternatives and why this one

- Packages could be fetched when a lookup needs them. The engineer **confirmed on 2026-12-24** the reason for fetching at the start: a project opened online can then be explored offline.
- The .NET SDK could resolve packages. The engineer **confirmed on 2026-12-24** the reason for the app's own resolver: the bundle has a compiled library and reference assemblies, and no SDK.
- The packs could be the ones for iOS. The code takes `osx-arm64`, because any platform's copy reads the same and nuget.org has no ASP.NET Core pack for iOS, as a comment in [PackageStore](../../../Native/Semantics/PackageStore.cs) says.
- The cache could sit in Caches. It is in Application Support, so it stays readable offline, as [StorageDirectory](../../../App/Services/StorageDirectory.swift) says.

## Pitfalls and failure modes

- Only nuget.org is asked, so a private package is listed as not being there.
- Offline, an installed version that fits the range is used. Without one, the reason is that nuget.org could not be reached.
- A project file that cannot be read is left out without an entry in the list. Its packages are simply not downloaded.
- A response larger than 256 MB fails like a broken connection, and a package that would unpack to more than 1 GB is refused.
- Closing the workspace does not stop a native download that already runs. Its packages stay useful for the next time.

## Practice

- Trace a folder with only Markdown. Expected answer: no failures, no requests and no capsule, because the total stays 0.
- Trace `Version="13.0.3"` when that version is on disk. Expected answer: it counts in the total and returns without a request.
- Trace tapping **Pull** twice while packages download. Expected answer: the second `downloadPackages` returns at its first line.
