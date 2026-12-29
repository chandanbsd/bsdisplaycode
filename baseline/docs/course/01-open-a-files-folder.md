# Open a Files folder
covers: opening a Files folder, listing its readable files, and displaying the first and later pages

## The flow

```mermaid
flowchart LR
    Import[Open Folder] --> Access[Hold access to the folder]
    Access --> Scan[List readable files]
    Scan --> First[Read README.md or the first known file]
    First --> Session[New WorkspaceSession]
    Session --> Tree[Sidebar tree]
    Session --> Background[Index, download and load conversations beside reading]
    Tree --> Select[Select another file]
    Select --> Page[Read and show the page]
```

Notice that the first page is read before the session exists. A folder that cannot be read therefore leaves the last workspace on screen. [Architecture flow](../architecture/README.md#open-a-folder)

## Walkthrough

1. **Open Folder** presents SwiftUI's `fileImporter` for folders. The URL it returns is security-scoped: iPadOS allows access only between a start and a stop call. `FolderAccess` ties both to the life of an object, and `deinit` runs when nothing refers to the object any more.

   ```swift
   init(_ url: URL) {
       self.url = url
       isAccessing = url.startAccessingSecurityScopedResource()
   }

   deinit {
       if isAccessing { url.stopAccessingSecurityScopedResource() }
   }
   ```

   The workspace keeps it inside `Origin.folder(FolderAccess)`, an enum case that carries a value. [Screen](../../../App/Views/ReaderScreen.swift), [workspace](../../../App/Model/SourceWorkspace.swift)
2. `ReaderModel` runs on the main actor, Swift's name for code that may touch the UI. Listing a large folder there would freeze the window, so a detached task does it. `await` gives the main actor back until the list is ready.

   ```swift
   let folder = FolderAccess(url)
   let workspace = try await Task.detached(priority: .userInitiated) { try SourceWorkspace.open(folder) }.value
   try await open(workspace)
   ```

   This runs inside `perform`, which allows one action at a time and turns a thrown error into an alert. [Reader model](../../../App/Model/ReaderModel.swift)
3. `WorkspaceDirectory` walks the folder and asks `LanguageRegistry` about each entry. iPadOS treats some folders, such as `.xcodeproj` and `.xcassets`, as single documents. The registry lists the ones worth entering.

   ```swift
   guard !name.hasPrefix(".") || configurationFolders.contains(name), isRustPrograms || !skippedDirectoryNames.contains(name) else { return false }
   return !isPackage || readablePackageExtensions.contains((name as NSString).pathExtension.lowercased())
   ```

   `bin` usually holds build output, but `src/bin` is where Cargo keeps programs, so it is entered. A folder with a `CACHEDIR.TAG` file, such as Cargo's `target`, is not: tools use that file to mark what they can make again.

   A file in a format that the registry does not know is listed as plain text if it is at most 2 MB and its first 8,000 bytes look like text.

   [Workspace directory](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceDirectory.swift), [language registry](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/LanguageRegistry.swift)
4. The model reads `README.md` at the root, in any letter case, or else another README, or else the first file in a known format. Then it creates a `WorkspaceSession`, which arranges the files into a tree for SwiftUI's `OutlineGroup`. [Session](../../../App/Model/WorkspaceSession.swift), [file tree](../../../App/Model/FileNode.swift)
5. `SourceReader` is an actor, a type whose methods run one at a time and off the main thread. It decodes the text by its byte order mark or as UTF-8, colors it, and returns a `ReadingPage`. [Source reader](../../../App/Services/SourceReader.swift)
6. `start()` begins three background tasks: [downloading C# packages](07-download-what-a-workspace-needs.md), loading the saved [conversations with models](15-ask-a-model-about-code.md), and indexing. Indexing covers [Swift and C-family](09-navigate-swift-and-apple-code.md), [Java](11-navigate-a-java-project.md), [Python](12-navigate-a-python-project.md), [Rust](13-navigate-a-rust-project.md) and [Go](14-navigate-a-go-project.md). Its result reaches the sidebar as one value:

   ```swift
   background.append(Task { [weak self, intelligence] in
       if let overview = await intelligence.prepare() { self?.overview = overview }
   })
   ```

   `[weak self]` lets a closed session go away while the task still runs. `@Observable` on the class makes SwiftUI redraw views that read `overview`.

## Alternatives and why this one

- The folder could be copied into the app and stay in the library. The engineer **confirmed on 2026-12-24** the reason for reading it in place: it avoids a second copy of a folder that Files already has.
- One model could hold the state of whatever workspace is open. The session has a stated reason: work reports to the session it was started for, so a late result can never show up in the wrong one. [Session](../../../App/Model/WorkspaceSession.swift)

## Pitfalls and failure modes

- Hidden folders are skipped, except known ones for configuration such as `.github`. Folders named `bin`, `obj`, `node_modules` or `__pycache__`, folders with a `CACHEDIR.TAG`, and all symbolic links are skipped too. The one exception is `src/bin`. With nothing left, the window shows **No Files to Read**.
- The file list is made once. A file added later appears when the folder is opened again.
- A folder is not added to **Downloaded**. That list holds repositories only.

## Practice

- Trace a folder with `readme.MD`, `src/Program.cs` and `obj/Generated.cs`. Expected answer: `readme.MD` opens, `src/Program.cs` is in the tree, and `obj` is not entered.
- Trace tapping two files quickly. Expected answer: `perform` ignores the second tap while the first page is being read, and rows are disabled meanwhile.
- Trace opening a second folder while the first is still being indexed. Expected answer: `show` closes the first session, its task is cancelled, and the overview of the second is set only on the second session.
