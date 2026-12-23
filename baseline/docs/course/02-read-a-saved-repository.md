# Read a saved Git repository
covers: cloning public HTTPS repositories and reopening, switching, updating, or removing their on-device copies

## The flow

```mermaid
flowchart TD
    Clone[Clone Repository] --> Objects[Bare Git objects and refs]
    Refresh[Refresh Branches] --> Refs[Fetch and prune remote refs]
    Pull[Pull] --> Refs
    Objects --> Tip[Resolve initial tip]
    Refs -->|Pull| Tip
    Refs -->|Refresh Branches| Branches[Updated branch list]
    Switch[Select another branch] --> Cached{Saved revision for branch?}
    Cached -->|Yes| Export[Use or export revision snapshot]
    Cached -->|No| Tip
    Tip --> Export
    Export --> Manifest[Record branch and revision]
    Manifest --> Read[Open workspace]
    Reopen[Open Downloaded entry] --> Read
```

The branch list may contain a mix of fetched refs and saved branches. Saving a snapshot records the branch's last-opened commit. [Architecture flow](../architecture/README.md#clone-open-switch-or-pull-a-repository)

## Walkthrough

1. The clone sheet passes the URL to `RepositoryLibrary.clone`. The Swift actor trims whitespace, checks URL properties and returns an existing entry when the URL matches one already saved. A new entry gets a private UUID directory. [SwiftUI screen](../../../App/Views/ReaderScreen.swift), [repository library](../../../App/Services/RepositoryLibrary.swift)
2. Swift passes the URL and local path through the C bridge. libgit2 clones into a bare repository, which stores objects and refs separately from the reader's exported source. The library looks for the remote default branch, `main`, `master`, then the first available branch.

   ```swift
   let available = try branches(at: location)
   let preferred = try value { reader_default_branch(git, $0) }
   guard let branch = [preferred, "main", "master"].first(where: available.contains) ?? available.first else {
       throw ReaderError.message("This repository has no branches to read.")
   }
   ```

   [Repository library](../../../App/Services/RepositoryLibrary.swift), [libgit2 bridge](../../../Native/Git/ReaderGit.c)
3. The C exporter walks the selected commit tree via `is_exportable_file`. It copies C#, Markdown, MSBuild XML, and `.dll` files alongside Swift, `.swiftinterface`, Objective-C/C++/C/Metal, Xcode/SwiftPM/CocoaPods files, plists/entitlements/privacy manifests, localization files, storyboards/xibs, Core Data `contents` inside `.xcdatamodel/`, image files inside `.xcassets/`, JSON, and XML. Swift moves the completed temporary directory into `Snapshots/<revision>/` and atomically writes `Repository.json`. Reopening a downloaded entry reads that manifest's selected revision. A missing export can be rebuilt from local Git data. [C exporter](../../../Native/Git/ReaderGit.c), [repository library](../../../App/Services/RepositoryLibrary.swift)
4. **Refresh Branches** fetches with pruning, then combines direct `origin` refs with cached and current branches. A normal branch selection uses a saved revision if present. For a branch without one, it resolves the locally fetched ref. **Pull** fetches and resolves the fresh tip for the selected branch. The leading `+` in the refspec lets Git update tracking refs after forced changes.

   ```c
   char *refspecs[] = {"+refs/heads/*:refs/remotes/origin/*"};
   ```

   [C fetch options](../../../Native/Git/ReaderGit.c), [repository library](../../../App/Services/RepositoryLibrary.swift)
5. On a branch switch or changed Pull, the model rebuilds the tree, closes Split View and clears both histories. It opens the file from the main pane if the path still exists, otherwise it opens the root README or first supported file. A same-revision Pull shows **Up to date** and keeps the reading panes. Each of these opens, and the same-revision Pull, also starts the [package download](07-download-what-a-workspace-needs.md) and `WorkspaceIntelligence.prepare`, which caches the non-C# index under `Application Support/Indexes/` keyed by repository ID and revision. A confirmed **Remove** from the library deletes the UUID directory and the repository's decompiling answer, and leaves the shared package cache. [Reader model](../../../App/Model/ReaderModel.swift), [workspace intelligence](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIntelligence.swift), [SwiftUI screen](../../../App/Views/ReaderScreen.swift), [repository library](../../../App/Services/RepositoryLibrary.swift)

## Alternatives and why this one

- A single reusable checkout could replace its contents on each branch switch. **Inferred** rationale for bare Git storage plus per-revision copies is that readers can reopen independently retained branch snapshots without a network fetch or a mutable checkout. [Repository library](../../../App/Services/RepositoryLibrary.swift)

## Pitfalls and failure modes

- Anonymous HTTPS URLs are required. Redirects are turned off, and a missing branch tip or failed fetch produces an alert. The last saved snapshot remains reopenable after a fetch failure. [Repository library](../../../App/Services/RepositoryLibrary.swift), [C bridge](../../../Native/Git/ReaderGit.c)
- Refreshing refs does not advance cached revision selections by itself. A previously opened branch can stay selectable after upstream pruning because the branch picker includes the cached map. Pull on a deleted remote branch fails when its ref cannot be resolved. [Repository library](../../../App/Services/RepositoryLibrary.swift)
- Export finishes before the selected revision is saved. The UI opens that revision afterward, so an error during the latter step can leave the displayed page on the prior workspace. [Repository library](../../../App/Services/RepositoryLibrary.swift), [reader model](../../../App/Model/ReaderModel.swift)

## Practice

- Trace **Refresh Branches** after a previously opened branch advances upstream. Expected outcome is a changed tracking ref and the same cached revision when that branch is selected normally.
- Trace **Pull** when the active branch is force-pushed and the new revision omits the open file. Expected outcome is a new manifest revision and the default opening file for the new snapshot.
