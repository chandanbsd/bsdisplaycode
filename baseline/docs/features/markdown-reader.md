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
    Link --> Workspace[Open indexed file or current-document fragment]
    Link --> OS[Use the system web or mail handler]
```

1. Select a Markdown file to open it in **Rendered**.
2. Use the segmented control to switch between **Rendered** and **Source**.
3. Activate a supported link in Rendered. Local links can open indexed files in the workspace. Web and mail links use the iPad's URL handler.

Both views follow the light or dark appearance set by the [reader theme](reader-themes.md).

## When things go wrong

If the rendered document reports that it could not be displayed, switch to **Source**. If a local link does not open a destination, look for the target in the file sidebar.

## Limits today

Rendered Markdown blocks image resources. Local links are limited to the visible file list, and only same-document fragment navigation stays in the current rendered page. [Read Markdown in the course](../course/04-read-markdown.md)
