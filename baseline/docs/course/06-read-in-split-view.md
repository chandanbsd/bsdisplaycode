# Read two files in Split View
covers: keeping the main reading pane in place, opening destinations in the second pane, and restoring or swapping reading positions

## The flow

```mermaid
flowchart LR
    Toggle[Split View] --> Empty[Main pane and an empty second pane]
    Empty --> Open[Select a file or follow a link in either pane]
    Open --> Second[Destination in the second pane]
    Second -->|Back| Restore[Previous place in the second pane]
    Second -->|Make Main| Swap[Panes swap, both histories are cleared]
    Second -->|Close Split View| Main[Main pane only]
```

While the view is split, everything that opens goes to the second pane. The main pane never moves on its own. [Architecture flow](../architecture/README.md#read-in-split-view)

## Walkthrough

1. A pane and its way back are one value, `PaneHistory`. The model has one for the main pane and an optional one for the second, so "is the view split?" is simply whether the second exists.

   ```swift
   private var main = PaneHistory()
   private var second: PaneHistory?
   ```

   `PaneHistory` is a `struct`, which Swift copies on assignment. A `mutating` method is one that changes it in place. [Panes](../../../App/Model/ReadingPane.swift), [reader model](../../../App/Model/ReaderModel.swift)
2. Files, names, Markdown links and candidates all end in one method. The page is read first, so a failure changes nothing:

   ```swift
   let page = try await reader.read(location, in: workspace)
   if isSplit {
       second?.show(page)
   } else {
       main.show(page, from: origin)
   }
   ```

3. Showing a page remembers the current one with its `ReadingPosition`: whether source is shown, and what was at the top. `ReadingPosition` is a `class`, so the view and the history share one object, and scrolling updates both.
4. `ReadingArea` lays the panes out by the window's orientation. SwiftUI does not report it, so a small UIKit view in the screen does. The area works out a rectangle for each pane, the line between them and the [chat](15-ask-a-model-about-code.md):

   ```swift
   let halves = isLandscape ? code.divided(atDistance: code.width / 2, from: .minXEdge)
       : code.divided(atDistance: code.height / 2, from: .minYEdge)
   ```

   Only the places change while the chat comes and goes, so no page is laid out from scratch. `ForEach` recognizes a pane by its page after a swap. [Reading area](../../../App/Views/Reading/ReadingArea.swift), [orientation reader](../../../App/Views/Reading/InterfaceOrientationReader.swift)
5. Changing the width wraps lines differently. `PositionedTextView` remembers the character at the top and scrolls back to it after layout. If that hides the lines an open chat is about, it scrolls to them. The Markdown page does the same with a text node and a character. [Code view](../../../App/Views/Reading/CodeTextView.swift), [Markdown view](../../../App/Views/Reading/MarkdownView.swift)
6. **Make Main** swaps the two pages with their positions. `replace` clears each history, so neither pane has a **Back** afterwards.

## Alternatives and why this one

- Positions could be stored as pixels. A character survives line wrapping when the width changes, as the comment in `MarkdownView` says.
- The size of the window could decide the arrangement. A wide window on an upright iPad is still in portrait, so its size alone does not tell, as the comment on `InterfaceOrientationReader` says.

## Pitfalls and failure modes

- The first page in the second pane has nothing to go back to. **Back** works after a second one replaces it.
- The main pane's **Back** is hidden while the view is split, and returns when it closes unless the panes were swapped.
- Selecting the file that the second pane already shows does nothing. A link to a heading in it opens it again.
- Another workspace, another branch or a Pull with a new commit returns to one pane.

## Practice

- Trace Split View, two files from the sidebar, then **Back** in the second pane. Expected answer: the main file is unchanged, and the first of the two returns at its position.
- Trace **Make Main**, **Close Split View**, then look for **Back**. Expected answer: the promoted page stays and there is no **Back**, because `replace` cleared the history.
- Trace a link to `#setup` tapped in the main pane. Expected answer: the main pane stays, and the same file opens in the second pane at **Setup**.
