# 00003 Reader split view
date: 2026-12-07

Split View keeps a file visible while the reader follows definitions, opens related documents, or browses the workspace.

## End state

```mermaid
flowchart LR
    subgraph Portrait
        direction TB
        PM["Main file"] --- PN["Second pane"]
    end
    subgraph Landscape
        direction LR
        LM["Main file"] --- LN["Second pane"]
    end
```

```mermaid
flowchart LR
    Single["Single view · Parser.cs"] -->|Turn on Split View| Empty["Main · Parser.cs<br/>Second pane · Empty"]
    Empty -->|Select Helpers.cs in the sidebar| Pair["Main · Parser.cs<br/>Second pane · Helpers.cs"]
    Pair -->|Follow a definition| Result["Main · Parser.cs<br/>Second pane · Token.cs"]
    Result -->|Back in second pane| Pair
    Pair -->|Make Main| Swap["Main · Helpers.cs<br/>Second pane · Parser.cs"]
    Swap -->|Turn off Split View| Close["Single view · Helpers.cs"]
```

- [ ] Use the **Split View** toolbar control while reading a file to place that file in the main pane at its current reading position. The second pane starts empty.
- [ ] In portrait, stack the main pane above the second pane. In landscape, place the main pane to the left. Each pane gets half of the reader area. Rotating the iPad preserves both files, their reading positions, and the second pane's Back history.
- [ ] While split view is on, selecting a file in the sidebar or following a C# definition or supported local Markdown link from either pane opens the destination in the second pane. This includes a destination in the same file as the main pane. A C# jump resolves in the file where the reader tapped the symbol. External web and mail links open through the iPad's URL handler.
- [ ] The panes scroll independently. The main file stays at its reading position while the reader navigates in the second pane. If a destination is unavailable, both panes stay at their current locations.
- [ ] **Back** in the second pane restores the previous file or location at its reading position. Back is disabled when the second pane has no earlier location.
- [ ] **Make Main** swaps the two open files and preserves their reading positions. The former main file becomes the starting location of a fresh Back history in the second pane.
- [ ] Turning off Split View returns to the main file at its current reading position. Turning it on again starts with an empty second pane. In single view, workspace navigation and Back use the single reading pane.
- [ ] Verify the reader on an iPad simulator in both orientations. Exercise sidebar navigation, C# definitions and local Markdown links from both panes, Back, Make Main, and returning to single view.

## Arrival decisions

### D1. Stack the panes in portrait and place them side by side in landscape

Portrait stacking gives both readers the available width for long lines. Side-by-side panes in portrait would make each file narrower.

### D2. Route workspace navigation to the second pane

A pinned main file gives the reader a place to return to while browsing the sidebar or following a link. Having sidebar selections replace the main file would make ordinary browsing move that reference point.

### D3. Start with an empty second pane and use Make Main to swap

The reader chooses the first destination by navigating. **Make Main** lets them keep comparing the two open files after changing which one is pinned. Starting with a fresh second pane after promotion would remove the former main file from the comparison.

### D4. Give the second pane its own Back history

The reader can retrace destinations while keeping their reference point visible. A shared Back history could take them away from the main file.

### D5. Keep the main file when closing Split View

The main file is the place the reader chose to keep. Keeping the last interacted-with file could turn an incidental tap into a change of reading context.

## Settles

None.
