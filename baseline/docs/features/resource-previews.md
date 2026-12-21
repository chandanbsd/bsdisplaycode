# Preview Apple resources
covers: inspecting asset catalogs, string catalogs, localized strings, and property lists in read-only Preview or Source mode

## What it is and why

Apple projects store images, colors, translations, entitlements, and privacy declarations in structured files that are hard to scan as raw JSON or XML. Code Reader opens supported resource files in a read-only **Preview** with a **Source** toggle in the pane header.

## Who can use it

Anyone opening an `.xcassets` `Contents.json`, `.xcstrings`, `.strings`, `.plist`, `.entitlements`, or `.xcprivacy` file in a folder or repository.

## What a person can do

```mermaid
flowchart LR
    Select[Select a supported resource file] --> Preview[Read structured Preview]
    Preview <-->|View picker| Source[Read highlighted Source]
    Preview --> Filter[Search keys and translations in string files]
```

1. Select a supported resource file in the sidebar. It opens in **Preview** by default.
2. In asset catalog `Contents.json` files, view color swatches with hex and alpha values and inline previews of sibling image files.
3. In `.xcstrings` and `.strings` files, use the search field to filter localization keys and translations across locales.
4. In `.plist`, `.entitlements`, and `.xcprivacy` files, expand nested dictionaries and arrays in a collapsible tree.
5. Toggle **Source** in the segmented control to inspect and copy the raw, syntax-highlighted JSON or XML. In [Split View](split-view.md), each pane keeps its own Preview/Source choice.

## When things go wrong

- If an image file named in `Contents.json` is absent from the snapshot, the row shows **Image asset not present in this snapshot**.
- If a property list cannot be parsed structurally, a message instructs you to switch to **Source** to view the raw XML.

## Limits today

`.stringsdict`, `.storyboard`, `.xib`, and Core Data model `contents` files are recognized as resources in the sidebar but do not have structured previews yet; they open in the highlighted source view. [Preview Apple resources and framework rules](../course/10-preview-apple-resources-and-rules.md)
