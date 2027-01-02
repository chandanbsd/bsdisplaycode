# 00008 Mermaid diagrams
date: 2026-12-31

Rendered Markdown draws ` ```mermaid ` code blocks as diagrams instead of showing their source. Engineers keep architecture and flow diagrams in Markdown, such as a `master-plan.md`, and today the Rendered view shows only the diagram's text.

## End state

```mermaid
flowchart LR
    Block["mermaid code block"] --> Draw{"Mermaid draws it?"}
    Draw -->|yes| Diagram["Diagram fitted to the page"]
    Draw -->|no| Fallback["Note: Diagram couldn't be drawn<br/>+ the original code block"]
    Diagram -->|tap| Sheet["Full-screen sheet<br/>pinch to zoom, Done"]
    Sheet -->|Done| Diagram
```

```mermaid
flowchart LR
    subgraph Build
        Pin["Pinned version + sha256"] --> Fetch["Fetched at build,<br/>checked, kept out of git"]
    end
    Fetch --> App["Inside the app<br/>no network at reading time"]
    App --> Page["Rendered page<br/>the document's own scripts stay off"]
```

- [ ] In **Rendered**, every ` ```mermaid ` block that Mermaid can draw shows as a diagram. **Source** is unchanged and still shows the Markdown text.
- [ ] Diagrams use Mermaid's `default` theme when the app appearance is light and its `dark` theme when it is dark, and switch when the appearance changes. Colours and styles an author sets inside the diagram's own source still apply.
- [ ] A diagram is scaled down to fit the width of the page column. A diagram narrower than the column keeps its natural size and is not stretched.
- [ ] Tapping any diagram opens a full-screen sheet over the whole screen, including when Split View is on. The sheet supports pinch to zoom and panning, and a **Done** button closes it and returns to the page at the same reading position.
- [ ] When a diagram can't be drawn, whatever the reason (a syntax error, a diagram type Mermaid does not support, or the library failing to load), the reader sees the line "Diagram couldn't be drawn." followed by the original code block. The rest of the page is unaffected, and one failing diagram does not stop the others from drawing.
- [ ] Drawing needs no network, and nothing is sent anywhere, in line with [ADR 0002](../adr/0002-source-leaves-only-when-asked.md).
- [ ] A Markdown file's own `<script>` still does not run, and the page's content security policy still blocks network loads, images and other scripts. The diagram code is the app's own, separate from the document.
- [ ] The Mermaid version is pinned and its sha256 is checked at build, the way libgit2 and cmark-gfm are. The file is not committed to the repository. `THIRD_PARTY_INVENTORY.json` and `THIRD_PARTY_NOTICES.md` list Mermaid, the licence notices of Mermaid and the libraries it bundles travel with the app, and `Scripts/check-licenses.py` covers the new entry.
- [ ] The reading position still saves and restores in a document with diagrams, and the Markdown course page and architecture documentation describe the new behaviour.
- [ ] Verify on an iPad simulator in light and dark, in single view and Split View: open a Markdown file with a wide diagram (such as the flowchart in `master-plan.md`), a narrow one, and one with a deliberate syntax error. Tap a diagram, zoom, and close the sheet.

## Arrival decisions

### D1. Diagram colours follow the app appearance with Mermaid's own themes
Why: they look right in both appearances, are the palette readers already know from GitHub-style Mermaid, and need the least custom code. Colours an author sets in the diagram source keep working.
Not taken: an always-light card, because a bright white block sits badly in the dark page. Colours matched to the page's own code background and link blue, because they need extra setup and can clash with an author's colours.

### D2. A diagram that can't be drawn falls back to its code block with a one-line note
Why: the reader keeps the content, and the note explains why it is not a picture. It is what Rendered shows today, plus the explanation.
Not taken: the code block with no note, because the reader could not tell an unsupported diagram from a broken one. Mermaid's own error text, because it is technical noise in a reader app.

### D3. A diagram shrinks to fit the page, and a tap opens a full-screen zoomable view
Why: a large diagram needs a way to be read at a legible size, and shrinking alone can make the text too small on an iPad.
Not taken: shrinking with no way to enlarge, because large diagrams become unreadable. Natural size with sideways scrolling inside the block, because the engineer preferred a dedicated viewer for large diagrams.

### D4. The full-screen view is a native sheet, not an overlay in the page
Why: the point of the view is to show the diagram larger, and in Split View a page overlay would be limited to half the screen. The sheet gives native pinch-zoom and a **Done** button. The diagram stays on the iPad, so ADR 0002 holds.
Not taken: an overlay inside the page, because it is limited to the pane's size.

### D5. Mermaid is a pinned download at build time, not a committed file
Why: libgit2 and cmark-gfm already follow this pattern, with a pinned version and a checked sha256. The repository stays small, and a minified 3 MB file never has to be reviewed in a diff.
Not taken: committing `mermaid.min.js` to the repository, because it grows the repository with each version and cannot be reviewed. Loading it from a network address when a document is opened, because it would not work offline and would involve the network.

### D6. Every diagram is tappable, including ones that already fit
Why: one rule is easier to learn than a size threshold, and a small diagram can still be worth enlarging. The file was silent on this, so the agent decided it. Say if you want it changed.

## Settles
- Design system: add to the Rendered Markdown part of `baseline/design-system/README.md` that diagrams use Mermaid's `default` theme in light and its `dark` theme in dark, and that a tap opens a full-screen zoomable view.
- No ADR or standard.
