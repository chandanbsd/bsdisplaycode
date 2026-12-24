# Read Markdown
covers: displaying Markdown as rendered HTML or selectable source and following links from the rendered page

## The flow

```mermaid
flowchart LR
    File[Markdown file] --> Reader[SourceReader]
    Reader --> Parse[cmark-gfm renders HTML]
    Parse --> Anchors[MarkdownDocument adds heading identifiers]
    Anchors --> Web[WKWebView]
    Reader --> Source[UITextView with the source]
    Web --> Link{Tapped link}
    Link -->|Heading of this page, one pane| Web
    Link -->|Workspace file, or any heading in Split View| File
    Link -->|http, https, mailto| System[System URL handler]
```

One page holds both the source and the HTML, so switching between them reads nothing again. [Architecture flow](../architecture/README.md#read-markdown)

## Walkthrough

1. `SourceReader` sends the text to `reader_markdown`. The C function turns on GitHub's table, autolink, strikethrough, tag filter and task list extensions. HTML that the document itself contains is left out. [Source reader](../../../App/Services/SourceReader.swift), [C bridge](../../../Native/Git/ReaderGit.c)
2. cmark-gfm renders headings without identifiers, so a link such as `#setup` would have no target. `MarkdownDocument` adds them the way GitHub does: lower case, a hyphen for each space, and a number when two headings are the same. Swift checks the regular expression between `#/` and `/#` when it compiles:

   ```swift
   self.html = html.replacing(#/<h([1-6])>((?s:.*?))<\/h\1>/#) { heading in
   ```

   [Markdown document](../../../App/Model/MarkdownDocument.swift)
3. The picker in the pane's header is bound to that pane's `ReadingPosition`, so each pane has its own mode. `@Bindable` makes a two-way binding out of an observable object.

   ```swift
   @Bindable var position = pane.position
   Picker(pane.file.isMarkdown ? "Markdown view" : "Resource view", selection: $position.showsSource) {
   ```

   [Reading pane](../../../App/Views/Reading/ReadingPaneView.swift)
4. `MarkdownView` wraps UIKit's `WKWebView` for SwiftUI through `UIViewRepresentable`. The page's own scripts are off, and its content security policy blocks everything except inline styles. The base address is `reader-doc://source/<path>`, so a relative link becomes a workspace path without any code of ours. [Markdown view](../../../App/Views/Reading/MarkdownView.swift)
5. The app's script for the reading position runs in a separate *content world*. It can see the page, but the page cannot see it.
6. Before the web view follows a link, it asks its delegate. A heading of the same page may scroll in place while there is one pane. Any other link is cancelled and handed to the app, which opens workspace files itself and gives web and mail links to iPadOS.

   ```swift
   if isInDocument, !routesLocalLinks { return .allow }
   onLink(url)
   return .cancel
   ```

## Alternatives and why this one

- SwiftUI can draw simple Markdown by itself. The engineer **confirmed on 2026-12-24** the reason for a web view: cmark-gfm already produces HTML for tables, code blocks and task lists.
- The scroll position could be saved in pixels. It is saved as a text node and a character, which survive line wrapping when the pane changes width, as the comment above the script says.

## Pitfalls and failure modes

- Images do not load, whether they are remote or in the workspace.
- A link to a file that is not listed does nothing in a single pane and shows an alert in Split View.
- In a single pane, a link to a heading of another file opens that file at its start. Split View follows the heading, and an unknown heading gives an alert.
- If rendering fails, Rendered says so and **Source** still works.

## Practice

- Trace `../README.md#setup` tapped in `docs/guide.md` with Split View on. Expected answer: the root README opens in the second pane, scrolled to **Setup** if that heading exists.
- Trace a document with two headings called **Usage**. Expected answer: the identifiers are `usage` and `usage-1`.
- Trace a `<script>` in a Markdown file. Expected answer: cmark-gfm leaves it out, and the web view would not run it.
