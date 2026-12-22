# Read Markdown
covers: switching between Rendered and Source views and opening supported Markdown links

## What it is and why

Markdown opens as a formatted document with support for headings, tables, fenced code, task lists and other GitHub Flavored Markdown. Switch to **Source** to select and copy the raw text.

## Who can use it

Anyone with a `.md` or `.markdown` file in an open folder or downloaded repository.

## What a person can do

```mermaid
flowchart LR
    Choose[Choose a Markdown file] --> Rendered[Read Rendered]
    Rendered <-->|View picker| Source[Read selectable Source]
    Rendered --> Link[Activate a link]
    Link --> Workspace[Open an indexed file or follow a heading link]
    Link --> OS[Use the system web or mail handler]
```

1. Select a Markdown file to open it in **Rendered**.
2. Use the segmented control to switch between **Rendered** and **Source**. Each pane in [Split View](split-view.md) has its own Markdown mode.
3. Activate a supported link in Rendered. In single-pane mode, a heading link within the current file scrolls the document in place and a cross-file link opens the target file at the start. In Split View, local files and heading links open in the second pane, including headings in the document already shown in the main pane. Web and mail links use the iPad's URL handler.

Both views follow the light or dark appearance set by the [reader theme](reader-themes.md).

## When things go wrong

If the rendered document reports that it could not be displayed, switch to **Source**. In Split View, a local link to an unavailable file or heading shows an alert. Look for the file in the sidebar or check the heading in Rendered mode.

## Limits today

Rendered Markdown blocks image resources. Local file links are limited to files recognized and indexed in the open workspace. [Read Markdown in the course](../course/04-read-markdown.md)
