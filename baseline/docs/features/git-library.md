# Use the Git library
covers: downloading, reopening, switching, updating, and removing copies of public Git repositories

## What it is and why

The Downloaded library keeps repository copies on the iPad, along with the selected branch and its saved revision. Readers can reopen a downloaded repository and move among already available branches without a connection.

## Who can use it

Anyone using Code Reader who has an anonymous HTTPS clone URL can download a public Git repository. Opening a previously downloaded revision uses on-device data.

## What a person can do

```mermaid
flowchart LR
    Clone[Clone Repository] --> Saved[Downloaded library entry]
    Saved --> Open[Open saved branch and revision]
    Open --> Select[Choose a branch]
    Open --> Pull[Pull selected branch]
    Select --> Open
    Pull --> Open
    Saved --> Remove[Confirm removal]
```

1. Choose **Clone Repository**, enter the HTTPS clone URL, then tap **Clone**. The app opens the initial branch and adds the repository to **Downloaded**.
2. Reopen the downloaded item to return to its saved branch. The toolbar shows the branch, and an open file's header shows the short commit identifier.
3. Tap the branch name to choose another branch. A download icon marks other branches with saved revisions. **Refresh Branches** updates the list when connected.
4. Tap **Pull** to open the selected branch's current remote revision. Pull follows the remote tip, including after a force-push. A branch switch or a Pull that opens a new revision keeps your file open if it still exists and returns to a single reading pane. A same-revision Pull shows **Up to date** and keeps the current panes. Opening a repository, switching branches and Pull also start a [package download](package-downloads.md).
5. From **Downloaded**, swipe for **Remove** or use **Remove Download** in the context menu, then confirm removal of that iPad copy. Its [decompiling answer](library-code.md) is forgotten too. Downloaded packages and library sources stay.

## When things go wrong

- A rejected URL shows an alert. Enter the public HTTPS clone URL without credentials, a query or a fragment.
- If the remote is unreachable, dismiss the alert and continue reading the saved copy. Pull or refresh again when the remote is reachable.
- If the app closed during a clone, the unfinished copy is removed the next time the library opens. Clone it again.
- Pull on a branch that was removed upstream can fail while the saved revision is still readable. Use the branch picker to select another branch.

## Limits today

The library reads public repositories over HTTPS without signing in, and cannot push. An address that redirects is refused, so enter the final one. Pull replaces the branch's earlier saved revision. A repository saved before the app could read Rust and Go does not show those files until a Pull finds a new revision, or until you remove and clone it again. [Read a saved Git repository](../course/02-read-a-saved-repository.md)
