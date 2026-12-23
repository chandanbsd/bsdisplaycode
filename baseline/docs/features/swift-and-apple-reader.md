# Read and navigate Swift and Apple projects
covers: browsing Swift, C-family, Metal, and Apple project files with outlines, symbol search, symbol details, definition lookup, upstream Swift source and Apple documentation links

## What it is and why

Code Reader reads Swift, Objective-C, C, C++ and Metal, and the files that describe Apple projects: Xcode projects, workspaces and schemes, `.xcconfig`, `Package.swift`, `Package.resolved` and Podfiles. You can move through a project that you never built.

## Who can use it

Anyone who opens a folder or repository with such files. No account or build is needed. A connection is needed only for upstream Swift source and documentation links.

## What a person can do

```mermaid
flowchart LR
    Open[Open a project] --> Sidebar[See targets, schemes and packages]
    Open --> Read[Read colored source]
    Read --> Outline[Outline of the file]
    Outline --> Details[Symbol Details]
    Read --> Symbols[Search the workspace in Symbols]
    Read --> Tap[Tap a name]
    Tap -->|One match| Jump[Read the declaration]
    Tap -->|Several| Choose[Choose Destination]
    Tap -->|Standard Swift type| Upstream[Read upstream source]
    Tap -->|Apple framework| Docs[Links to Apple's documentation]
```

1. Open a folder or repository. **Project** in the sidebar lists targets, schemes, package versions, pods and build settings files, and **Frameworks** lists the [rule packs](framework-rules.md) that apply.
2. Tap a name or macro to go to its declaration. When several fit, **Choose Destination** lists them. In [Split View](split-view.md) it opens in the second pane.
3. Tap **Outline** to see the types and members of the file. Tap one to jump to it, or its info button for **Symbol Details**: documentation, the types above and below it, callers, calls and references.
4. Tap **Symbols** to search the workspace. Exact names come first, then names that start with the text, then names that contain it.
5. Tap a standard type such as `String` or `URL` to read its open-source file. It is downloaded once and then stays readable offline. The header shows the Swift release, which can differ from the project's. For `Int` and `UInt` it says **Source template**, because Swift generates them from that file.
6. For names that may come from Apple's frameworks, a sheet offers links to Apple's documentation.

## When things go wrong

- If a name has no declaration, an alert gives the reason. In Swift files that import an Apple framework, documentation links appear instead. They are suggestions, and a page may not exist.
- If upstream source cannot be downloaded, the same sheet says why and offers documentation.
- If **Symbols** says that files are not included, the project has more than 5,000 source files, and names in the rest cannot be found.

## Limits today

Names are matched by how they are written, not by type, so a common method name can have many candidates. **Outline** is not available for Metal files or downloaded source, and names in downloaded Swift files cannot be tapped. [Navigate Swift and Apple code](../course/09-navigate-swift-and-apple-code.md)
