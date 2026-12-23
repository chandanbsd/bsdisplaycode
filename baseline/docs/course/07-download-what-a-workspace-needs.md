# Download what a workspace needs
covers: downloading the .NET packs and NuGet packages a C# workspace depends on, from opening it to the status list and retry

## The flow

```mermaid
flowchart LR
    Open[Open a folder or repository] --> Start[ReaderModel starts a download]
    Pull[Pull with no new commit] --> Start
    Retry[Try Again] --> Start
    Start --> Bridge[reader_restore on a background queue]
    Bridge --> Projects[Read project files]
    Projects --> Fetch[Fetch packs and packages]
    Fetch --> Cache[(Package cache)]
    Fetch --> Progress[Progress capsule]
    Fetch --> Failed[Failure list]
```

Reading does not wait for this. The result is a cache that later definition lookups use without contacting nuget.org for packages. [Architecture flow](../architecture/README.md#download-what-a-c-workspace-depends-on)

## Walkthrough

1. Every opened workspace ends in `show`, which calls `downloadPackages`. That method tags the run with a new `UUID` and starts a Swift `Task` that no other operation waits for. Callbacks and results from an older tag are dropped.

   ```swift
   let id = UUID()
   download = id
   packages = .downloading(finished: 0, total: 0)
   ```

   `Packages` is a Swift enum whose cases carry values, and the SwiftUI screen switches over it to draw the capsule or the failure button. [Reader model](../../../App/Model/ReaderModel.swift), [SwiftUI screen](../../../App/Views/ReaderScreen.swift)
2. The native call blocks, so Swift runs it on a global dispatch queue and wraps it in `withCheckedContinuation`, which turns a callback into a value an `async` function can return. A C function pointer cannot capture Swift values. `Unmanaged` passes the progress object through as an opaque pointer and keeps it alive until the call returns.

   ```swift
   let context = Unmanaged.passRetained(Progress(progress))
   defer { context.release() }
   ```

   [PackageDownloads](../../../App/Services/CSharpAnalyzer.swift)
3. On the C# side, `UnmanagedCallersOnly` exports a static method under a C name, and `delegate* unmanaged` is the matching function pointer type.

   ```csharp
   [UnmanagedCallersOnly(EntryPoint = "reader_restore")]
   internal static unsafe nint RestorePackages(
       nint root, nint framework, nint cache, delegate* unmanaged<nint, int, int, void> progress, nint context)
   ```

   [AOT exports](../../../Native/Semantics/Exports.cs)
4. `Restore.Run` returns at once when the workspace has no C# files. Otherwise it asks for the .NET runtime pack, reads the projects, follows their project references and collects each project's `PackageReference` items. A version can come from the reference itself or from `Directory.Packages.props`, and the project's target framework decides which assemblies fit. A runtime pack is the package that holds the compiled code behind .NET or ASP.NET Core.

   ```csharp
   // Any copy that is already here will do, so opening offline asks for nothing.
   if (store.Installed(dependency) is { } installed) return Task.FromResult<Package?>(installed);
   ```

   [Restore](../../../Native/Semantics/Restore.cs), [project reader](../../../Native/Semantics/SourceProject.cs)
5. Several projects can want the same package. A `ConcurrentDictionary` of `Lazy<Task>` starts each request once, and a `SemaphoreSlim` lets four run at a time. A `Task` is C#'s handle on asynchronous work, like a JavaScript promise.

   ```csharp
   requests.GetOrAdd($"{dependency.Id}/{dependency.Range}", _ => new Lazy<Task<Package?>>(async () =>
   ```

   [Restore](../../../Native/Semantics/Restore.cs)
6. Unless the lowest version of the range is already on disk, `PackageStore` reads the version list from nuget.org and picks the version NuGet would pick. It then follows each package's own dependencies. A project's direct reference wins over them, and otherwise the highest request wins.

   ```csharp
   if (chosen.TryGetValue(package.Id, out var existing) && existing.Version >= package.Version) continue;
   chosen[package.Id] = package;
   pending.AddRange(package.Dependencies(framework).Where(dependency => !pinned.Contains(dependency.Id)));
   ```

   A package is a zip file. Only its manifest, DLLs and symbol files are unpacked, leaving out Windows builds and translations, and older frameworks when a newer build is there. [Package store](../../../Native/Semantics/PackageStore.cs)
7. Each failure is recorded by name with a reason. The screen shows **1 download failed** or a count, and opens a popover with the list and **Try Again**, which calls `downloadPackages` again. [SwiftUI screen](../../../App/Views/ReaderScreen.swift)

## Alternatives and why this one

- Packages could be fetched when a lookup first needs them. **Inferred** rationale for fetching as the workspace opens is that a workspace opened while online can then be explored offline. The cache sits in Application Support so that iPadOS does not clear it while the reader is offline, as a comment in [PackageDownloads](../../../App/Services/CSharpAnalyzer.swift) says.
- The .NET SDK's restore could do the resolution. **Inferred** rationale for the app's own resolver is that the bundle holds an AOT library and reference assemblies and no SDK. [Build script](../../../Scripts/build-native.sh)
- The runtime packs could be chosen for iOS. The code takes the `osx-arm64` packs because any platform's copy reads the same and nuget.org has no ASP.NET Core pack for iOS, as the comment in [PackageStore](../../../Native/Semantics/PackageStore.cs) says.

## Pitfalls and failure modes

- Only nuget.org is asked. A package from a private feed is listed as not on nuget.org. [Package store](../../../Native/Semantics/PackageStore.cs)
- Offline, an installed version that fits the range is used. With none, the entry reads that nuget.org could not be reached. [Package store](../../../Native/Semantics/PackageStore.cs)
- A project file that cannot be read produces one entry named **Packages**. [Restore](../../../Native/Semantics/Restore.cs)
- C# files with no project file still cause both runtime packs to be downloaded. [Restore](../../../Native/Semantics/Restore.cs)
- Opening another workspace hides the earlier download's status and does not cancel it. Nothing in the app removes cached packages. [Reader model](../../../App/Model/ReaderModel.swift), [repository library](../../../App/Services/RepositoryLibrary.swift)

## Practice

- Trace opening a folder that holds only Markdown. Expected answer is an empty failure list, no requests and no capsule.
- Trace a `PackageReference` with `Version="13.0.3"` when that version is already unpacked. Expected answer is that it counts in the progress total and returns without a request.
- Trace a reference with no version anywhere while offline. Expected answer is the range `*`, then an installed version if there is one, else a failure entry.
