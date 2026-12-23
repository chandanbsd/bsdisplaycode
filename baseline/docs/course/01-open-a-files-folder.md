# Open a Files folder
covers: opening a Files folder, indexing supported files, and displaying a reading page

## The flow

```mermaid
flowchart LR
    Import[Open Folder] --> Scope[Retain Files URL access]
    Scope --> Scan[Enumerate supported files]
    Scan --> Tree[Build sidebar tree]
    Scan --> First[Pick README.md or first file]
    First --> Page[Read and display page]
    Tree --> Selection[Reader selects another file]
    Selection --> Page
```

Folder access stays alive with the workspace. The first page uses the same reader actor as later file selections. [Architecture flow](../architecture/README.md#open-a-folder)

## Walkthrough

1. **Open Folder** presents a SwiftUI `fileImporter` with the `.folder` uniform type. The callback starts an asynchronous model operation. `FolderAccess` acquires security-scoped access and releases it in `deinit` if it acquired access successfully. [SwiftUI screen](../../../App/Views/ReaderScreen.swift), [folder access](../../../App/Model/SourceWorkspace.swift)
2. The main-actor model hands enumeration to a detached task, which lets the file system scan run outside the UI actor. The selected URL and its access are stored together in `.folder(folder)`.

   ```swift
   let opened = try await Task.detached(priority: .userInitiated) {
       try SourceWorkspace.read(folder.url, origin: .folder(folder))
   }.value
   ```

   [Reader model](../../../App/Model/ReaderModel.swift)
3. `SourceWorkspace.read` consults `LanguageRegistry.builtIn` to classify visible regular files across C#, Swift, Objective-C, Objective-C++, C, C++, Metal, Apple project/configuration/resource formats, JSON, XML, and Markdown. It descends into readable Apple package bundles listed in `LanguageRegistry.readablePackageExtensions` (such as `.xcodeproj`, `.xcworkspace`, `.xcassets`, `.xcdatamodeld`, and `.lproj`) while skipping other OS package bundles. The workspace retains relative paths, and the file tree splits each path into folders and leaves for the SwiftUI `OutlineGroup`. [Swift workspace](../../../App/Model/SourceWorkspace.swift), [language registry](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/LanguageRegistry.swift), [SwiftUI screen](../../../App/Views/ReaderScreen.swift)
4. The model prefers a root `README.md` case-insensitively and falls back to the first naturally sorted path. `SourceReader` decodes text, then dispatches to Roslyn for C#, cmark-gfm HTML for Markdown, or `ReaderIntelligence` highlighters for Swift, C-family, and config/JSON/XML files. A new workspace starts with a single pane. A successful sidebar selection records the previous location in single-pane mode. In Split View it goes to the second pane. [Swift workspace](../../../App/Model/SourceWorkspace.swift), [reader model](../../../App/Model/ReaderModel.swift)
5. With the first page on screen, the model starts two background tasks beside reading: [downloading what the C# projects depend on](07-download-what-a-workspace-needs.md) and running `WorkspaceIntelligence.prepare` to [index Swift/C-family code and Apple project metadata](09-navigate-swift-and-apple-code.md). The sidebar and reading stay usable meanwhile. [Reader model](../../../App/Model/ReaderModel.swift)

## Alternatives and why this one

- Copying the picked tree into app storage could make it reopenable from the library. **Inferred** rationale for retaining the scoped URL is that it lets the reader browse the Files provider's existing copy without another tree on disk. [Folder access and workspace origin](../../../App/Model/SourceWorkspace.swift)

## Pitfalls and failure modes

- Hidden files, non-allow-listed package bundles, symbolic links and directories named `bin`, `obj` or `node_modules` are skipped. A workspace with zero supported files opens to **No Source Files**. [Swift workspace](../../../App/Model/SourceWorkspace.swift), [language registry](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/LanguageRegistry.swift), [SwiftUI screen](../../../App/Views/ReaderScreen.swift)
- Folder selection errors and thrown file reads appear in the alert. Opening a folder is session-scoped. The Downloaded library is populated from repository manifests. [SwiftUI screen](../../../App/Views/ReaderScreen.swift), [reader model](../../../App/Model/ReaderModel.swift)

## Practice

- Trace a folder with `readme.MD`, `src/Program.cs` and `obj/Generated.cs`. Expected outcome is `readme.MD` opens first, `src/Program.cs` appears in the tree, and `obj` is skipped.
- Trace opening `src/Program.cs` after the first page. Expected outcome is an added history entry for `readme.MD` and C# highlighting for the new page.
