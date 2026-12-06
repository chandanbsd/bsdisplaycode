# Read Markdown
covers: displaying Markdown as rendered HTML or selectable source and following links from the rendered page

## The flow

```mermaid
flowchart LR
    File[Markdown file] --> Reader[Read source through Swift]
    Reader --> Parse[cmark-gfm returns HTML]
    Reader --> Source[Selectable SwiftUI source]
    Parse --> Web[Render in WKWebView]
    Web --> Link{Tapped link}
    Link -->|Same document fragment| Web
    Link -->|Indexed workspace path| File
    Link -->|HTTP, HTTPS or mailto| System[System URL handler]
```

A reading page contains the original text and the rendered fragment. Both views draw from that page. [Architecture flow](../architecture/README.md#read-markdown)

## Walkthrough

1. Opening Markdown invokes the `SourceReader` actor. It keeps the decoded source and sends a UTF-8 string to `reader_markdown`. The C parser registers table, autolink, strikethrough, tag filter and task list extensions, then returns HTML. [Reader actor](../../../App/ReaderModel.swift), [cmark-gfm bridge](../../../Native/Git/ReaderGit.c)
2. The SwiftUI screen defaults to **Rendered** and resets to it when the selected file changes. **Source** displays the same page text in a selectable monospaced SwiftUI view.

   ```swift
   Picker("Markdown view", selection: $markdownSource) {
       Text("Source").tag(true)
       Text("Rendered").tag(false)
   }
   ```

   [SwiftUI screen](../../../App/CodeReaderApp.swift)
3. A `UIViewRepresentable` places `WKWebView` inside SwiftUI. The view loads HTML with a `reader-doc://source` base URL carrying the current file path. JavaScript is disabled and the content security policy permits inline styling while blocking external resources. [Markdown view](../../../App/MarkdownView.swift)
4. The WebKit navigation delegate permits same-document fragment links. For other link clicks it cancels normal web navigation and passes the URL to SwiftUI. An indexed local file is opened through the model. HTTP, HTTPS and mail links go to the system URL handler. [Markdown view](../../../App/MarkdownView.swift), [SwiftUI link handler](../../../App/CodeReaderApp.swift)

## Alternatives and why this one

- SwiftUI text can display the raw file directly, as the Source mode does. **Inferred** rationale for the web view in Rendered mode is that cmark-gfm already emits structured HTML for content such as tables and fenced code. [Markdown bridge](../../../Native/Git/ReaderGit.c), [Markdown view](../../../App/MarkdownView.swift)

## Pitfalls and failure modes

- A missing HTML result displays a rendering error in the web view. The same reading page still contains Source mode text. [Reader actor](../../../App/ReaderModel.swift), [Markdown view](../../../App/MarkdownView.swift)
- A local link opens only when its URL path matches an indexed file. A relative link to a PNG has no indexed destination, and rendered image resources are blocked by the page policy. [SwiftUI link handler](../../../App/CodeReaderApp.swift), [Markdown view](../../../App/MarkdownView.swift)
- Fragment navigation is allowed inside the current document. Cross-file links select the matching file through the normal open flow, which has no anchor parameter. [Markdown view](../../../App/MarkdownView.swift), [reader model](../../../App/ReaderModel.swift)

## Practice

- Trace a relative link from `docs/guide.md` to `../README.md`. Expected outcome is that the resolved workspace path opens the indexed root README.
- Trace a web link and a remote image in the same file. Expected outcome is system handling when the link is activated and a blocked image load in Rendered mode.
