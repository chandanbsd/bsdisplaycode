# Read two files in Split View
covers: keeping the main reading pane in place, opening destinations in the second pane, and restoring or swapping reading positions

## The flow

```mermaid
flowchart LR
    Toggle[Enable Split View] --> Layout[Keep the main pane and show an empty second pane]
    Layout --> Destination[Select a file or follow a local link in either pane]
    Destination --> Read[Read destination through SourceReader]
    Read --> Second[Open destination in the second pane]
    Second -->|Back| Restore[Reopen previous second pane with its position]
    Second -->|Make Main| Swap[Swap the panes and clear second history]
    Second -->|Close Split View| Main[Keep the main pane]
```

Split View fits inside the detail column of the sidebar navigation. The two panes belong to the same workspace and keep independent positions. Either can also show [library code](08-read-library-code.md) reached from it. [Architecture flow](../architecture/README.md#read-in-split-view)

## Walkthrough

1. The toolbar calls `ReaderModel.toggleSplit` when a main pane exists. `ReaderScreen` lays out the panes by the window scene's interface orientation. `AnyLayout` lets SwiftUI switch the arrangement of the same pane views. `ForEach` identifies each pane by its page ID, which travels with it when the panes swap. [SwiftUI screen](../../../App/Views/ReaderScreen.swift), [reader model](../../../App/Model/ReaderModel.swift)
2. The sidebar calls `openFile`. A symbol action in any code view carries the originating pane and UTF-16 offset to `goToDefinition` (opening the **Choose Destination** sheet when non-C# navigation returns multiple candidates). A rendered Markdown link carries its URL and originating pane ID to the model. Each path reads the destination before calling `showDestination`. Under Split View, the model saves the previous second pane when there is one.

   ```swift
   if let previous = secondPane {
       secondHistory.append((previous.page.location, previous.position))
   }
   secondPane = next
   ```

   [Reader model](../../../App/Model/ReaderModel.swift)
3. UIKit records the character nearest the top of the viewport and its vertical offset. After a size change it lays out the text again and restores that anchor. In Rendered Markdown, an app script in a WebKit content world saves the nearest article text node, character offset and viewport position, with a fallback to vertical scroll pixels. The web view restores the saved position after a resize or a page load that reuses it. [Code view](../../../App/Views/Reading/CodeTextView.swift), [Markdown view](../../../App/Views/Reading/MarkdownView.swift)
4. **Back** in the second pane rereads the last saved location and attaches the existing `ReadingPosition`, which carries both `showsMarkdownSource` and `showsResourceSource`. **Make Main** swaps the two panes with their positions and clears the second pane's history. **Close Split View** drops the second pane and its history. The main single-pane history is available again after closing. [Reader model](../../../App/Model/ReaderModel.swift)

## Alternatives and why this one

- Saving only the vertical pixel offset can recover that distance in a viewport with the same wrapping. The comment in `MarkdownView` explains the use of text node offsets. They survive line wrapping when the pane changes width. The text view also maps a character back to the new layout. [Markdown position script](../../../App/Views/Reading/MarkdownView.swift), [code view](../../../App/Views/Reading/CodeTextView.swift)

## Pitfalls and failure modes

- The first second-pane destination creates no second-pane history entry. Back becomes available after a second destination replaces the first. Selecting the same file already in that pane leaves it in place, while a link with a heading fragment can open a different position in that file. [Reader model](../../../App/Model/ReaderModel.swift)
- A failed read, definition lookup or local Markdown link leaves the visible panes and their history in place and shows an alert. [Reader model](../../../App/Model/ReaderModel.swift)
- Opening another workspace, switching branches or applying a changed Pull clears the pane state. Refreshing the branch list and a same-revision Pull preserve it. [Reader model](../../../App/Model/ReaderModel.swift)

## Practice

- Trace **Split View**, two sidebar selections, then **Back** in the second pane. The main file stays open and the second pane returns to the first selection with its saved position.
- Trace **Make Main**, then **Close Split View**. The promoted page remains visible with its reading position.
- Trace a rendered link to `#setup` from the main pane in Split View. If the heading exists, the main view stays at its current position and a second view of the document opens at `Setup`.
