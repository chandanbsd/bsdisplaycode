# Read a saved Git repository
covers: cloning public HTTPS repositories and reopening, switching, updating, or removing their on-device copies

## The flow

```mermaid
flowchart TD
    Clone[Clone Repository] --> Bare[Bare clone in Git/]
    Bare --> Tip[Commit of the default branch]
    Refresh[Refresh Branches] --> Fetch[Fetch and prune]
    Pull[Pull] --> Fetch
    Fetch -->|Refresh| List[New branch list]
    Fetch -->|Pull| Tip
    Switch[Select a branch] --> Known{Opened before?}
    Known -->|Yes| Saved[Commit it was read at]
    Known -->|No| Tip
    Saved --> Export[Export files, unless the snapshot exists]
    Tip --> Export
    Export --> Manifest[Write Repository.json]
    Manifest --> Clean[Delete snapshots no branch uses]
    Clean --> Read[Open the workspace]
    Reopen[Tap a Downloaded entry] --> Read
```

Notice that `Repository.json` is written after the files it describes. A folder with that file is a complete repository, and one without it is an unfinished clone. [Architecture flow](../architecture/README.md#clone-open-switch-or-pull-a-repository)

## Walkthrough

1. The clone sheet passes the address to `RepositoryLibrary`. It is an actor, and Git blocks for as long as the network does. Swift normally runs actors on a small shared pool of threads, so this one brings its own queue:

   ```swift
   private let queue = DispatchSerialQueue(label: "RepositoryLibrary", qos: .userInitiated)
   nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }
   ```

   An address that is already saved returns the saved copy. [Repository library](../../../App/Services/RepositoryLibrary.swift)
2. `GitRepository` calls the C bridge, and libgit2 makes a bare clone: Git's objects and refs with no checked-out files. C functions here return an error message or null, and give a value through a pointer. `check` turns that into Swift's `throws`:

   ```swift
   private static func check(_ message: NativeBuffer.Pointer?) throws {
       if let message = NativeBuffer.git(message) { throw ReaderError(message) }
   }
   ```

   The library opens the remote's default branch, or `main`, `master` or the first one. [Git repository](../../../App/Services/GitRepository.swift), [C bridge](../../../Native/Git/ReaderGit.c)
3. The export walks the commit's tree in C and asks Swift about each file through a function pointer. The answer comes from the same `LanguageRegistry` that lists a Files folder, plus DLLs for C# lookups and images for asset previews.

   ```swift
   return LanguageRegistry.builtIn.shouldExport(path: folder + name) ? 1 : 0
   ```

   [Git repository](../../../App/Services/GitRepository.swift), [language registry](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/LanguageRegistry.swift)
4. Files go into a temporary folder, which is then moved to `Snapshots/<commit>/`. An empty marker named `export-v4-<commit>` is written last. When a new version of the app exports other files, its number is raised, and old snapshots are made again from the local clone. The marker sits outside the snapshot, so a repository cannot contain it.
5. **Refresh Branches** fetches and updates the list. **Pull** fetches and moves the current branch to the remote's commit. The leading `+` lets Git accept a rewritten branch:

   ```c
   char *refspecs[] = {"+refs/heads/*:refs/remotes/origin/*"};
   ```

   Selecting a branch that was opened before stays at the commit it was read at, so it works offline.
6. After a switch or Pull, only commits that some branch points to in `cachedRevisions` keep their snapshot. The model shows the workspace in a new session and reopens the main pane's file if it still exists. [Reader model](../../../App/Model/ReaderModel.swift)
7. **Remove** deletes the repository's folder, its decompiling answer and its saved index. Downloaded packages and library sources stay, because other projects may use them.

## Alternatives and why this one

- One checkout could be changed in place on each switch. **Inferred** reason for a bare clone with one folder per commit: every opened branch stays readable offline, and a failed export never damages what is on screen.
- The library could be a list in one file. Each repository describes itself instead, so one that cannot be read does not hide the others, as the comment on `entries()` says.

## Pitfalls and failure modes

- An address with a user name, password, query or fragment is rejected, and redirects are not followed. Paste the final HTTPS clone URL.
- A clone that was interrupted leaves a folder without `Repository.json`. `removeUnfinishedClones` deletes it when a window loads the library.
- The number in `exportMarker` was not raised when Rust, Go and page template files became readable. A snapshot from an earlier build therefore still counts as finished and has none of them. They appear when a Pull finds a new commit, when a branch opens for the first time, or after removing and cloning the repository again.
- Pull fails when the branch no longer exists on the remote. The saved commit stays readable, and the branch stays in the list because it was opened before.
- Each window loads the list of repositories itself, so a second window does not see a new clone until it loads the list again.

## Practice

- Trace **Refresh Branches** after an opened branch moved on the remote, then select that branch. Expected answer: the ref has changed, but the branch opens at its old commit until **Pull**.
- Trace **Pull** after a force-push that removed the open file. Expected answer: a new revision in the manifest, the old snapshot deleted unless another branch uses it, and the README or first file on screen.
- Raise the number in `exportMarker` and reopen a repository in airplane mode. Expected answer: the snapshot is exported again from the bare clone, without a network.
