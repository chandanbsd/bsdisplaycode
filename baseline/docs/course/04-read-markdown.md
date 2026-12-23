# Read Markdown
covers: displaying Markdown as rendered HTML or selectable source and following links from the rendered page

## The flow

```mermaid
flowchart LR
    File[Markdown file] --> Reader[Read source through Swift]
    Reader --> Parse[cmark-gfm returns HTML]
    Reader --> Source[Selectable UIKit source]
    Parse --> Web[Render in WKWebView]
    Web --> Link{Tapped link}
    Link -->|Same document fragment in single-pane mode| Web
    Link -->|Indexed workspace path or Split View heading| File
    Link -->|HTTP, HTTPS or mailto| System[System URL handler]
```

A reading page contains the original text and the rendered fragment. Both views draw from that page. [Architecture flow](../architecture/README.md#read-markdown)

## Walkthrough

1. Opening Markdown (`location.file.isMarkdown`) invokes the `SourceReader` actor. It keeps the decoded source and sends a UTF-8 string to `reader_markdown`. The C parser registers table, autolink, strikethrough, tag filter and task list extensions, then returns HTML. [Reader actor](../../../App/Model/ReaderModel.swift), [cmark-gfm bridge](../../../Native/Git/ReaderGit.c)
2. The SwiftUI screen defaults a newly opened pane to **Rendered**. Each pane binds its picker to its own observable `ReadingPosition`. **Source** displays the same text in a selectable monospaced UIKit text view.

   ```swift
   @Bindable var position = pane.position
   Picker("Markdown view", selection: $position.showsMarkdownSource) {
       Text("Source").tag(true)
       Text("Rendered").tag(false)
   }
   ```

   [SwiftUI screen](../../../App/Views/ReaderScreen.swift)
3. `MarkdownDocument` adds IDs to the HTML headings cmark-gfm emits. It builds each ID from lowercase heading text and uses numerical suffixes for collisions. A `UIViewRepresentable` places `WKWebView` inside SwiftUI and loads the HTML with a `reader-doc://source` base URL carrying the current file path. The view disables page JavaScript and uses a content security policy to permit inline styling and block external resources. [Markdown view](../../../App/Views/Reading/MarkdownView.swift)
4. In single-pane mode, the WebKit navigation delegate permits same-document fragment links. For other link clicks, and for all local links in Split View, it cancels normal web navigation and passes the URL to SwiftUI. The model opens indexed local files. In Split View it passes Markdown fragments to `SourceReader` for validation, and WebKit scrolls the new second pane to the matching heading when the page loads. HTTP, HTTPS and mail links go to the system URL handler. [Markdown view](../../../App/Views/Reading/MarkdownView.swift), [SwiftUI link handler](../../../App/Views/ReaderScreen.swift), [reader model](../../../App/Model/ReaderModel.swift)

## Alternatives and why this one

- SwiftUI text can display the raw file directly, as the Source mode does. **Inferred** rationale for the web view in Rendered mode is that cmark-gfm already emits structured HTML for content such as tables and fenced code. [Markdown bridge](../../../Native/Git/ReaderGit.c), [Markdown view](../../../App/Views/Reading/MarkdownView.swift)

## Pitfalls and failure modes

- A missing HTML result displays a rendering error in the web view. The same reading page still contains Source mode text. [Reader actor](../../../App/Model/ReaderModel.swift), [Markdown view](../../../App/Views/Reading/MarkdownView.swift)
- A local link opens only when its URL path matches an indexed file. A relative link to a PNG has no indexed destination, and rendered image resources are blocked by the page policy. Split View alerts for unavailable local files and missing Markdown headings. [Markdown view](../../../App/Views/Reading/MarkdownView.swift), [reader model](../../../App/Model/ReaderModel.swift)
- In single-pane mode, cross-file links open the indexed file at the start. In Split View, an explicit fragment for a Markdown file is part of the second pane's destination. [Markdown view](../../../App/Views/Reading/MarkdownView.swift), [reader model](../../../App/Model/ReaderModel.swift)

## Practice

- Trace a relative link from `docs/guide.md` to `../README.md#setup` with Split View active. Expected outcome is that the root README opens in the second pane at the `Setup` heading if that anchor exists.
- Trace a web link and a remote image in the same file. Expected outcome is system handling when the link is activated and a blocked image load in Rendered mode.
