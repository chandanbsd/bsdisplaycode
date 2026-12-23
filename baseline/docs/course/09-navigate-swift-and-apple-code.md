# Navigate Swift and Apple code
covers: indexing Swift, C-family, Metal, and Apple project files, highlighting them with UTF-16 spans, resolving three-way definitions, searching symbols, and inspecting outlines and hierarchies

## The flow

```mermaid
flowchart LR
    Open[Open folder or repository] --> Prepare[WorkspaceIntelligence.prepare]
    Prepare --> Lex[SwiftLexer and CFamilyLanguageProvider]
    Prepare --> Parse[AppleProjectParsers]
    Lex --> Index[WorkspaceIndex actor]
    Parse --> Summary[AppleProjectSummary in sidebar]
    Index --> Outline[Outline popover and SymbolDetailsView]
    Index --> Search[Symbols search sheet]
    Tap[Tap identifier or macro in CodeTextView] --> Resolve[WorkspaceIntelligence.resolveWithContext]
    Resolve -->|resolved| Jump[Open target in main or second pane]
    Resolve -->|ambiguous| Sheet[Choose Destination sheet]
    Resolve -->|unresolved| Alert[Error alert with reason]
```

Non-C# navigation runs inside the `ReaderIntelligence` Swift package without calling Roslyn or executing project manifests. It follows the [indexing](../architecture/README.md#index-a-workspace-and-discover-apple-projects) and [definition lookup](../architecture/README.md#jump-to-a-definition-c-and-non-c) flows.

## Walkthrough

1. When a workspace opens, `ReaderModel.show` launches a cancellable `Task` calling `WorkspaceIntelligence.prepare(workspace:)`. For Git repository revisions, it attempts to load a cached `PersistedWorkspaceIndex` JSON file from `Application Support/Indexes/` when the schema version, workspace key, and revision match. [Reader model](../../../App/Model/ReaderModel.swift), [workspace intelligence](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIntelligence.swift), [workspace index](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/WorkspaceIndex.swift)
2. `prepare` walks `workspace.files` by `LanguageID`:
   - `.swift` files run through `SwiftIndexer.index` (built on `SwiftLexer`) and `Package.swift` also runs through `AppleProjectParsers.parsePackageSwift`.
   - `.objectiveC`, `.objectiveCpp`, `.c`, `.cpp`, and `.metal` files run through `CFamilyLanguageProvider.index`.
   - `.xcodeProject`, `.xcodeWorkspace`, `.xcodeScheme`, `.xcconfig`, `.swiftPackageResolved`, and `Podfile` files run through `AppleProjectParsers`.
   - A matching Git cache supplies symbols, imports and framework calls directly. The reader indexes uncached sources and still parses project metadata, including the package manifest. [WorkspaceIntelligence](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIntelligence.swift), [SwiftIndexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftIndexer.swift), [CFamilyLanguageProvider](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/CFamily/CFamilyLanguageProvider.swift), [AppleProjectParsers](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Apple/AppleProjectParsers.swift)
3. `SwiftLexer` scans UTF-16 code units (`Array(source.utf16)`) in a single pass so every token range lines up directly with `NSString` and `UITextView`. It handles nested `/* /* */ */` block comments, raw strings (`#"..."#`), multiline strings, interpolation depth tracking, `#if`/`#available` directives, `@attribute` tokens, and `#macro` tokens. [SwiftLexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftLexer.swift)
4. When a user taps a link in a non-C# file, `ReaderModel.goToDefinition` calls `intelligence.resolveWithContext(at:in:)`. It finds the smallest reference covering the UTF-16 offset and checks for a [framework rule](10-preview-apple-resources-and-rules.md). If no rule applies, it calls `WorkspaceIndex.resolveDefinition`. Both paths return the same outcomes.

   ```swift
   public enum NavigationOutcome: Hashable, Sendable {
       case resolved(NavigationTarget)
       case ambiguous([NavigationTarget], reason: String)
       case unresolved(reason: String)
   }
   ```

   `resolveDefinition` prefers a unique qualifier match, then a unique enclosing-scope match, then a single workspace declaration. Otherwise it returns `.ambiguous` and the UI opens the **Choose Destination** sheet. [SymbolModels](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Symbols/SymbolDeclaration.swift), [WorkspaceIndex](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/WorkspaceIndex.swift), [SwiftUI screen](../../../App/Views/ReaderScreen.swift)
5. The toolbar exposes **Outline** (when the open file's descriptor includes `.fileOutline`) and **Symbols**. Tapping the info icon on an outline row opens `SymbolDetailsView`, which fetches `typeHierarchy`, `callHierarchy`, and `findReferences` from `WorkspaceIndex`. [SwiftUI screen](../../../App/Views/ReaderScreen.swift), [SymbolDetailsView](../../../App/Views/Sheets/FrameworkRulesView.swift)

## Alternatives and why this one

- Calling SourceKit or libclang would give compiler-accurate ASTs and cross-module types. **Inferred** rationale for zero-dependency token lexers and pure-data parsers is to keep the iPad bundle self-contained, fast offline, and free of Apple SDK redistribution. [LanguageRegistry](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/LanguageRegistry.swift), [THIRD_PARTY_NOTICES.md](../../../THIRD_PARTY_NOTICES.md)
- Returning the first matching symbol when multiple declarations share a name would skip a sheet. Returning `.ambiguous` avoids sending the reader to the wrong declaration, as noted on `WorkspaceIndex`. [WorkspaceIndex](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/WorkspaceIndex.swift)

## Pitfalls and failure modes

- The index covers local declarations. For unresolved Swift names, the reader can fetch selected upstream files or suggest Apple documentation based on imports.
- `WorkspaceIndex` enforces an LRU cap of `5_000` cached files. Very large workspaces can evict older snapshots. [WorkspaceIndex](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/WorkspaceIndex.swift)
- The Project section shows workspace references, package manifests and build configuration files alongside targets, schemes, pins and CocoaPods dependencies.
- Cached Git sources skip parsing on reopen. Project metadata is refreshed. Files folders are reindexed on open.

## Practice

- Trace tapping `load()` inside a file that defines `Service.load()` and `Client.load()`. Expected outcome is `.resolved` to the enclosing scope's method when `enclosingSymbol` matches, or `.ambiguous` listing both when called outside both scopes.
- Trace opening a `.swift` file containing emoji inside a string literal before a struct declaration. Expected outcome is valid UTF-16 highlight and declaration offsets matching `UITextView`.
- Trace `swift test --package-path Packages/ReaderIntelligence` and check the `SwiftIntegrationAndPerformance` suite. Expected outcome is the 500-file benchmark completes and reports elapsed seconds.
