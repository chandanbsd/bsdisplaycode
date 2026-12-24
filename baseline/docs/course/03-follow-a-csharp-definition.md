# Follow a C# definition
covers: resolving a C# symbol from the source view to a declaration in the workspace, across its projects, and returning with Back

## The flow

```mermaid
flowchart LR
    Tap[Tap a name] --> Offset[UTF-16 offset in the source]
    Offset --> Native[reader_resolve]
    Native --> Project[Find the file's project]
    Project --> Compile[Compile it with its references]
    Compile --> Bind[Bind the name with Roslyn]
    Bind -->|Declared in the workspace| Location[Path and offset]
    Bind -->|Declared outside| Library[Library code, chapter 8]
    Location --> Split{Split View?}
    Split -->|No| Main[Main pane, caller kept for Back]
    Split -->|Yes| Second[Second pane]
```

Colors come from syntax alone and are ready with the page. The projects are compiled only when a name is followed. [Architecture flow](../architecture/README.md#follow-a-name)

## Walkthrough

1. `Highlighter` parses the file with Roslyn, the C# compiler as a library, and marks names that can be followed with `isLink`. Offsets are in UTF-16 units, which Roslyn, Foundation and UIKit share. [Highlighter](../../../Native/Semantics/Highlighter.cs)
2. `CodeText` turns each marked span into a link whose address is the offset, such as `reader-symbol://offset/120`. Line numbers are inserted into the text afterwards, so the link remembers the offset in the source and not in the view. `UITextView` reports the tap to its delegate, which offers **Go to Definition**. [Code text](../../../App/Views/Reading/CodeText.swift), [code view](../../../App/Views/Reading/CodeTextView.swift)
3. `CSharpAnalyzer` calls `reader_resolve`. The call blocks, so it runs on a dispatch queue. `withCheckedContinuation` turns "call me when done" into something `await` can wait for:

   ```swift
   await withCheckedContinuation { continuation in
       DispatchQueue.global(qos: qos).async { continuation.resume(returning: work()) }
   }
   ```

   [C# analyzer](../../../App/Services/CSharpAnalyzer.swift)
4. On the other side, C# compiled ahead of time offers a C function. Exceptions cannot cross that border, so every failure becomes a JSON answer.

   ```csharp
   [UnmanagedCallersOnly(EntryPoint = "reader_resolve")]
   internal static nint Resolve(nint root, nint file, nint framework, nint cache, int offset, int decompile)
   ```

   [Exports](../../../Native/Semantics/Exports.cs)
5. `SourceWorkspace` reads every `.csproj` and picks the one that contains the file. With several, the deepest folder wins. `SourceProject` evaluates the XML as data: properties, conditions, items, the shared `Directory.Build` and `Directory.Packages.props` files, and imports inside the workspace. Targets and tasks never run. [Source workspace](../../../Native/Semantics/SourceWorkspace.cs), [project reader](../../../Native/Semantics/SourceProject.cs)
6. Each referenced project becomes a compilation of its own, linked into the next. A *compilation* is Roslyn's view of source plus references, and its *semantic model* knows what each name means. At a call, the whole call is bound, so the right overload is chosen:

   ```csharp
   if (expression.Parent is InvocationExpressionSyntax call && call.Expression == expression)
   {
       var info = model.GetSymbolInfo(call);
   ```

7. A declaration in the workspace comes back as a path and an offset, and `ReaderModel` opens it. In a single pane, `PaneHistory` keeps the exact place that was left, so **Back** returns to the caller. In Split View it opens in the second pane. A name declared elsewhere continues in [library code](08-read-library-code.md). [Reader model](../../../App/Model/ReaderModel.swift), [panes](../../../App/Model/ReadingPane.swift)

## Alternatives and why this one

- A search by name would need no compilation. The engineer **confirmed on 2026-12-24** the reason for binding: types and arguments tell apart declarations that share a name, as the test `ResolvesTheOverloadThatIsCalled` checks.
- The real MSBuild could evaluate projects. The code evaluates them as data because targets and tasks must never run, as the comment on `SourceProject` says.

## Pitfalls and failure modes

- A file that belongs to two projects in the same folder has no single meaning, and an alert says so. A circular project reference stops the lookup too.
- A project file that cannot be read is left out. Its files are then compiled as loose source, without the project's settings or references.
- When packages are missing, the alert says that the name cannot be resolved yet. During a download it also suggests trying again.
- A C# file in a hidden folder can be compiled but is not listed, so a jump into one fails with an alert.
- Compilations last for one lookup. The next tap builds them again.

## Practice

- Trace a call to a method with two overloads. Expected answer: the offset of the overload whose parameters fit the arguments.
- Trace a call into a referenced project. Expected answer: `Build` compiles that project first, and the result is a path in its folder.
- Break one of two `.csproj` files and follow a name in the other. Expected answer: `TryRead` returns null for the broken one, and the lookup still works.
