# Read code from .NET and packages
covers: following a C# name out of the workspace to original source, decompiled code or signatures, and consenting to decompiling

## The flow

```mermaid
flowchart TD
    Tap[Go to Definition] --> Resolve[Bind the name with Roslyn]
    Resolve -->|Declared outside the workspace| Find[Find the type in the implementation assemblies]
    Find --> Original{Published source?}
    Original -->|Yes| Write[Write a file into the package cache]
    Original -->|No| Allowed{License, author and reader allow decompiling?}
    Allowed -->|Ask| Waiver[Decompile Libraries alert]
    Waiver -->|Answer| Tap
    Allowed -->|Yes| Decompile[Decompile the type]
    Allowed -->|No| Signatures[Write its signatures]
    Decompile --> Write
    Signatures --> Write
    Write --> Page[Open like any C# file]
    Page --> Tap
```

The result is an ordinary reading page whose header says what kind of code it is. Its names can be followed too. [Architecture flow](../architecture/README.md#show-code-from-outside-the-workspace-c)

## Walkthrough

1. The lookup starts as in [Follow a C# definition](03-follow-a-csharp-definition.md). When the bound symbol has no declaration in a workspace file, the workspace hands it to `ExternalSource.Open` with the assemblies that hold method bodies.

   ```csharp
   return ExternalSource.Open(symbol, Implementation(project), store, decompiling);
   ```

   Reference assemblies describe an API without its code, so compiling uses them, and showing code needs the implementation assemblies from the downloaded packs. [Managed workspace](../../../Native/Semantics/SourceWorkspace.cs)
2. `Open` finds the outermost type again in a compilation made of those assemblies, using the symbol's documentation ID to land on the same member. [External source](../../../Native/Semantics/ExternalSource.cs)
3. It first tries for the author's own files. A PDB is a file of debugging symbols. It can name the source files and carry a Source Link map from build paths to URLs. The app reads the PDB beside or inside the DLL, or downloads it from the Microsoft or NuGet symbol server, then takes each source file from the PDB itself or from its URL. A `yield return` method produces these candidates one at a time, so a file is downloaded only when the previous one did not hold the declaration.

   ```csharp
   yield return (path.Replace('\\', '/').Split('/')[^1], Embedded(debug, handle) ?? Download(map, path, cache));
   ```

   [Source Link](../../../Native/Semantics/SourceLink.cs), [declaration finder](../../../Native/Semantics/Declarations.cs)
4. Without published source, decompiling is considered. The package and its author come before the reader's choice. A chain of conditional operators records why code is withheld, and `throw` carries the question back to the app.

   ```csharp
   withheld = !Licenses.IsOpenSource(path, store.Cache) ? "license"
       : OptsOut(found.ContainingAssembly) ? "marked"
       : decompiling == Decompiling.Never ? "declined" : null;
   if (withheld == null && decompiling == Decompiling.Ask)
       throw new DecompilingNotAsked(assembly.Name, version);
   ```

   The license check reads the package's manifest for a license expression in which every name is on a built-in list. `OptsOut` looks for `SuppressIldasmAttribute`. [Decompiling rules](../../../Native/Semantics/Decompiling.cs), [external source](../../../Native/Semantics/ExternalSource.cs)
5. The export turns that exception into a `waiver` result. Swift keeps where the reader was going in a `DecompilingWaiver` and shows an alert bound to it.

   ```swift
   func answer(_ waiver: DecompilingWaiver, accepted: Bool) async {
       allowDecompiling(accepted)
       await goToDefinition(at: waiver.offset, from: waiver.pane)
   }
   ```

   The answer is kept in user defaults for that repository or folder. [Reader model](../../../App/Model/ReaderModel.swift), [decompiling choice](../../../App/Services/DecompilingPermission.swift)
6. Decompiling uses `ICSharpCode.Decompiler` on the whole outer type. The app gives it its own assembly resolver over the downloaded files, because the library's resolver searches the disk for an installed .NET, which an iPad does not have. [External source](../../../Native/Semantics/ExternalSource.cs)
7. When neither works, `Signatures.Write` produces the type's public and protected members with no bodies. [Signatures](../../../Native/Semantics/Signatures.cs)
8. Each result is saved under `sources/` with a JSON note listing the assemblies it came with. A lookup inside such a file takes a second path, `ExternalSource.Follow`, which compiles that one file against the noted assemblies and may call `Open` again. Swift marks the `SourceFile` with its `ExternalCode`, so the header can read **Original source**, **Decompiled** or a **Signatures only** line. [Exports](../../../Native/Semantics/Exports.cs), [Swift workspace](../../../App/Model/SourceWorkspace.swift)

## Alternatives and why this one

- The reader could always decompile, which needs no symbol server. **Inferred** rationale for trying published source first is that it is what the author wrote, with names and comments. When a likely file cannot be downloaded, the search stops in favor of decompiled code, because another file would be a guess and decompiled code is complete, as a comment in [ExternalSource](../../../Native/Semantics/ExternalSource.cs) says.
- Consent could be the only test. The license and the author's opt-out come first, whatever the reader agreed to, as the comments in [ExternalSource](../../../Native/Semantics/ExternalSource.cs) and [Decompiling](../../../Native/Semantics/Decompiling.cs) say.
- The text could be returned in memory. It is written to a file so that the reader can show it, with a note so that references inside it can be followed, as the comment above `ExternalSource` says.

## Pitfalls and failure modes

- Before a runtime pack has been downloaded, a .NET name opens as signatures taken from the bundled reference assemblies. [External source](../../../Native/Semantics/ExternalSource.cs)
- A `PackageReference` to a package that is not on disk can leave a name unbound, and the alert says packages are missing. [Managed workspace](../../../Native/Semantics/SourceWorkspace.cs)
- A DLL committed to the workspace is not in the package cache, so it shows published source or signatures and is never decompiled. [Decompiling rules](../../../Native/Semantics/Decompiling.cs)
- Overloads in a published file are matched by parameter count and written type names, which can pick a neighbor of the intended one. [Declaration finder](../../../Native/Semantics/Declarations.cs)
- A lookup can take a few seconds while it fetches symbols and source. [PackageDownloads](../../../App/Services/CSharpAnalyzer.swift)

## Practice

- Trace a name from a package whose manifest gives its license as a file, when no published source is found. Expected answer is **Signatures only · not open source** with no waiver.
- Trace turning **Decompile External Code** off for a repository already set to **Allowed**. Expected answer is mode 0 and, where decompiled code would have been shown, **Signatures only · decompiling off**.
- Trace a second lookup from inside a decompiled file. Expected answer is `ExternalSource.Follow`, using the assembly list in that file's note.
