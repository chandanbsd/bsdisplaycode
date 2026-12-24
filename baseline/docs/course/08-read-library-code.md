# Read code from .NET and packages
covers: following a C# name out of the workspace to original source, decompiled code or signatures, and consenting to decompiling

## The flow

```mermaid
flowchart TD
    Tap[Go to Definition] --> Bind[Bind the name with Roslyn]
    Bind -->|Declared outside the workspace| Find[Find the type in the implementation assemblies]
    Find --> Original{Published source?}
    Original -->|Yes| Write[Write a file into the package cache]
    Original -->|No| Allowed{May it be decompiled?}
    Allowed -->|Not asked yet| Waiver[Decompile Libraries? alert]
    Waiver -->|Answer| Tap
    Allowed -->|Yes| Decompile[Decompile the type]
    Allowed -->|No| Signatures[Write its signatures]
    Decompile --> Write
    Signatures --> Write
    Write --> Page[Open like any C# file]
    Page --> Tap
```

The result is a file with a header that says what it is. Its names can be followed too. [Architecture flow](../architecture/README.md#show-code-from-outside-the-workspace-c)

## Walkthrough

1. The lookup starts as in [Follow a C# definition](03-follow-a-csharp-definition.md). A symbol with no declaration in the workspace goes on:

   ```csharp
   return ExternalSource.Open(symbol, Implementation(project), store, decompiling);
   ```

   *Reference assemblies* describe an API without its code, and compiling uses them. Showing code needs the *implementation assemblies* from the downloaded packs. [Source workspace](../../../Native/Semantics/SourceWorkspace.cs)
2. `Open` finds the same member in those assemblies by its documentation ID, a string such as `M:System.String.Trim`. [External source](../../../Native/Semantics/ExternalSource.cs)
3. It tries the author's own files first. A PDB, a file of debugging symbols, names the source files and can carry a *Source Link* map from build paths to URLs. The PDB is beside or inside the DLL, or on the Microsoft or NuGet symbol server. `yield return` produces the files one at a time, so the next is downloaded only if the last did not have the declaration.

   ```csharp
   yield return (path.Replace('\\', '/').Split('/')[^1], Embedded(debug, handle) ?? Download(map, path, cache));
   ```

   [Source Link](../../../Native/Semantics/SourceLink.cs), [declaration finder](../../../Native/Semantics/Declarations.cs)
4. Without published source, three questions decide about decompiling, in this order:

   ```csharp
   withheld = !Licenses.IsOpenSource(path, store.Cache) ? Withheld.License
       : Decompiler.OptsOut(found.ContainingAssembly) ? Withheld.Marked
       : decompiling == Decompiling.Never ? Withheld.Declined : null;
   if (withheld == null && decompiling == Decompiling.Ask)
       throw new DecompilingNotAsked(assembly.Name, version);
   ```

   The license must be an expression in the package's manifest, with every name on a fixed list. `OptsOut` looks for `SuppressIldasmAttribute`. [Licenses](../../../Native/Semantics/Licenses.cs), [decompiler](../../../Native/Semantics/Decompiler.cs)
5. The exception becomes a `waiver` answer. Swift keeps where the reader was going and shows an alert. The answer is stored for this repository or folder, and the same lookup runs again:

   ```swift
   func answer(_ waiver: DecompilingWaiver, isAccepted: Bool) async {
       session?.allowsDecompiling = isAccepted
       await followName(at: waiver.offset, from: waiver.pane)
   }
   ```

   `allowsDecompiling` is `Bool?`, where `nil` means not asked. [Reader model](../../../App/Model/ReaderModel.swift), [decompiling permission](../../../App/Services/DecompilingPermission.swift)
6. `ICSharpCode.Decompiler` rebuilds the whole outer type. It gets a resolver over the downloaded files, because its own searches the disk for an installed .NET, which an iPad does not have.
7. When neither works, `Signatures.Write` lists the public and protected members without bodies. [Signatures](../../../Native/Semantics/Signatures.cs)
8. The text is saved under `sources/`, with a JSON note that says what it is and which assemblies it came with. A lookup inside such a file goes to `ExternalSource.Follow`, which compiles that one file against the noted assemblies. Paths in the note are relative, because iPadOS moves the app's container on an update. [Source note](../../../Native/Semantics/SourceNote.cs)
9. Swift decodes the details into `ExternalCode`, and the header shows its title, such as **Original source** or **Decompiled**. [Source file](../../../App/Model/SourceFile.swift)

## Alternatives and why this one

- Everything could be decompiled, without symbol servers. The engineer **confirmed on 2026-12-24** the reason for trying published source first: it is what the author wrote, with names and comments. When a likely file cannot be downloaded, decompiled code is used, because another file would be a guess and decompiled code is complete, as a comment in `ExternalSource` says.
- The reader's agreement could be the only test. The license and the author come first, whatever the reader agreed to, as the comment on `Licenses` says.
- The text could stay in memory. As a file it opens like any other, and the note lets names inside it be followed.

## Pitfalls and failure modes

- Before the runtime pack is downloaded, .NET names open as signatures from the bundled reference assemblies.
- A DLL that is committed to the workspace is not in the package cache, so it is never decompiled.
- Overloads in published source are matched by parameter count and written type names, which can pick a neighbor.
- A lookup can take a few seconds while symbols and source are fetched.

## Practice

- Trace a package whose license is a file, with no published source. Expected answer: **Signatures only · not open source**, and no alert.
- Trace turning **Decompile External Code** off for a repository set to **Allowed**. Expected answer: mode `0`, and **Signatures only · decompiling off** where decompiled code would have been.
- Trace a second lookup from inside a decompiled file. Expected answer: `Exports` sees that the path is under `sources/` and calls `Follow`.
