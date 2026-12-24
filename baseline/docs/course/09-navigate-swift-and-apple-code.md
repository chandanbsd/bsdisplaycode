# Navigate Swift and Apple code
covers: indexing Swift, C-family, Metal, and Apple project files, resolving definitions, searching symbols, inspecting outlines and hierarchies, and opening upstream Swift source or Apple documentation

## The flow

```mermaid
flowchart LR
    Start[Session starts] --> Build[WorkspaceIndexBuilder]
    Build --> Manifests[Project files into AppleProjectSummary]
    Build --> Files[Each file through its LanguageProvider]
    Files --> Index[WorkspaceIndex]
    Manifests --> Sidebar[Project section]
    Index --> Outline[Outline and symbol details]
    Index --> Search[Symbols]
    Tap[Tap a name] --> Resolve[NameResolver]
    Index --> Resolve
    Resolve -->|One| Open[Open it]
    Resolve -->|Several| Choose[Choose Destination]
    Resolve -->|None, Swift| Outside[Upstream source or Apple documentation]
    Resolve -->|None, C-family| Alert[Reason in an alert]
```

The source is read as tokens. No compiler runs, and no manifest is executed. [Indexing](../architecture/README.md#index-a-workspace), [following a name](../architecture/README.md#follow-a-name)

## Walkthrough

1. `prepare()` starts the build and remembers its task. Every question waits for that task first, so an answer never comes from half an index.

   ```swift
   private func waitUntilPrepared() async {
       _ = await preparation?.value
   }
   ```

   `WorkspaceIntelligence` is an actor, so its state is safe while several callers wait. [Workspace intelligence](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIntelligence.swift)
2. Manifests come first: Xcode projects, workspaces and schemes, `.xcconfig`, `Package.swift`, `Package.resolved` and Podfiles. Each is read as text or data. [Apple models](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Apple/AppleProjectModels.swift), [parsers](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Apple/AppleProjectParsers.swift)
3. Then up to four files at a time go through their provider. A *task group* runs child tasks and hands back each result as it finishes:

   ```swift
   for _ in 0..<Self.maxConcurrentFiles { startNext() }
   while let change = await group.next() {
   ```

   Files whose contents match the saved index are skipped. [Index builder](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIndexBuilder.swift)
4. `SwiftLexer` splits source into tokens in one pass: nested comments, raw and multiline strings, interpolation, directives, attributes and macros. All hand-written lexers share `SourceCursor`, which walks UTF-16 units and counts lines, so an offset means the same in every language and in `UITextView`. [Lexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftLexer.swift), [cursor](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Support/SourceCursor.swift)
5. `SwiftIndexer` finds scopes by matching braces and records declarations, references, imports and calls. The C-family indexer does the same and marks prototypes and forward declarations as `forward`. [Swift indexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftIndexer.swift), [C-family indexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/CFamily/CFamilyIndexer.swift)
6. The index is a store, and a resolver decides. Each language has one type that conforms to the protocol `SymbolResolver`:

   ```swift
   switch language {
   case .java: JavaResolver(table: table, visibility: javaVisibility)
   case .python: pythonResolver
   case .rust: rustResolver
   case .go: goResolver
   default: NameResolver(table: table)
   }
   ```

   `SymbolTable` is a value, so a resolver answers from the files of the moment it was made. The protocol's extension gives every language references and hierarchies for free. [Workspace index](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/WorkspaceIndex.swift), [resolver protocol](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/SymbolResolver.swift)
7. `NameResolver` compares names. Members of the qualifier (`Store` in `Store.save`) come first, then declarations in exactly the scope the name is written in, then every declaration with that name. Extensions and prototypes are offered only when the definition is not in the workspace. [Name resolver](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/NameResolver.swift)
8. A Swift name with no declaration is looked up in a catalog of standard types. Its file is downloaded once from the tag `swift-6.2-RELEASE` and kept. For other names, a file that imports an Apple framework gets links to Apple's documentation. [Catalog](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftSourceCatalog.swift), [store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftSourceStore.swift), [documentation](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/AppleDocumentation.swift)
9. **Outline** and **Symbols** open sheets. **Symbol Details**, behind the info button of an outline row, shows documentation, types above and below, callers, calls and references. [Outline](../../../App/Views/Sheets/OutlineView.swift), [symbol search](../../../App/Views/Sheets/SymbolSearchSheet.swift), [details](../../../App/Views/Sheets/SymbolDetailsView.swift)

## Alternatives and why this one

- SourceKit or libclang would know every type. The engineer **confirmed on 2026-12-24** the reason for reading tokens: the app stays self-contained and works on a folder that was never built.
- The first match could simply open. A resolver never picks one by guessing, as the comment on `SymbolResolver` says, so several matches are a choice for the reader.
- Apple's headers could ship with the app. They cannot be bundled, as the comment on `AppleDocumentation` says, so names from Apple's frameworks lead to its website.

## Pitfalls and failure modes

- `a.save()` is matched by the text `a`, not by its type. When no type is called `a`, every `save` in the workspace may be offered.
- Inside a method, the scope is the method and not its type. A plain call to another member of the type is therefore not preferred over members of other types with the same name.
- Downloaded Swift files are not indexed, so their names cannot be tapped.
- The upstream version can differ from the project's toolchain. The header shows the tag.
- `Int` and `UInt` come from a generator template, and the header says **Source template**.
- The index holds 5,000 files. The **Symbols** sheet says how many were left out.
- A Swift lookup with no import of an Apple framework and no catalog entry only gives a reason.

## Practice

- Trace `Service.load()` and a plain `load()` inside a method of `Service`, when `Client` declares `load()` too. Expected answer: the qualifier leads the first one to `Service`. The second finds both, and **Choose Destination** opens.
- Trace tapping `String` offline for the first time in a file that imports SwiftUI. Expected answer: the download fails, and the sheet offers Apple's documentation with the reason.
- Open a folder twice and change one file in between. Expected answer: every file is read, and only the changed one is indexed again.
