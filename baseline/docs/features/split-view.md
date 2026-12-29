# Read two files in Split View
covers: opening two reading panes in one workspace and navigating, swapping, or closing them

## What it is and why

Split View keeps a main document visible while you read another file, look up a definition or follow a Markdown heading. The panes sit side by side in landscape and stack in portrait. The main pane is on the left or at the top. An open [chat](ask-a-model.md) is on the right of both.

## Who can use it

Anyone with a supported file open from a Files folder or a saved Git repository.

## What a person can do

```mermaid
flowchart LR
    Main[Open a file] --> Enable[Tap Split View]
    Enable --> Empty[Main file and an empty second pane]
    Empty --> Open[Select a file or follow a local link]
    Open --> Read[Read the destination in the second pane]
    Read -->|Back| Earlier[Return to the previous second-pane location]
    Read -->|Make Main| Swap[Swap the two panes]
    Read -->|Close Split View| Single[Keep the main pane]
```

1. Tap **Split View** in the reading toolbar. The empty pane prompts you to open a file or follow a link.
2. Choose a sidebar file or follow a definition or local Markdown link from either pane. It opens in the second pane. If a lookup has several matches, **Choose Destination** asks first. The sidebar marks both open files. Each pane scrolls independently and keeps its own **Rendered**/**Source** mode for Markdown or **Preview**/**Source** mode for supported Apple resources.
3. Use **Back** in the second pane to reopen its previous location where you left it. The button becomes available once a second destination has replaced the first.
4. Tap **Make Main** in the second pane to swap the panes. Neither pane can go back afterwards. Tap **Close Split View** to keep the main pane and return to one document.

## When things go wrong

A failed definition lookup, unreadable file or unavailable Markdown link shows an alert and leaves the current panes available. Dismiss the alert and open another file or follow another link.

## Limits today

Both panes belong to the same workspace, though either can show library source reached from it, such as [C# library code](library-code.md). Opening another workspace, switching branches or pulling a changed revision returns to a single pane. [Split View walkthrough](../course/06-read-in-split-view.md)
