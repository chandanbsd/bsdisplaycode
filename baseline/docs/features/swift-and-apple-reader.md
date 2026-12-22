# Read and navigate Swift and Apple projects
covers: browsing Swift, C-family, Metal, and Apple project files with outlines, symbol search, symbol details, and three-way definition lookup

## What it is and why

Code Reader reads Swift, Objective-C, Objective-C++, C, C++, Metal, and Apple project/configuration files (`.pbxproj`, `.xcworkspacedata`, `.xcscheme`, `.xcconfig`, `Package.swift`, `Package.resolved`, `Podfile`, `Podfile.lock`, `.podspec`). When an Apple project opens, the sidebar adds **Project** and **Frameworks** sections, and the toolbar provides **Outline** and **Symbols** to jump around the workspace.

## Who can use it

Anyone opening a Files folder or Git repository containing Swift, C-family, Metal, or Apple project files. No account, network connection, or build step is needed.

## What a person can do

```mermaid
flowchart LR
    Open[Open workspace] --> Sidebar[Browse Project, Frameworks, and Files]
    Open --> Read[Read highlighted source]
    Read --> Outline[Tap Outline for current file]
    Outline --> Details[Tap info icon for Symbol Details]
    Read --> Symbols[Tap Symbols to search workspace]
    Read --> Tap[Tap identifier or macro]
    Tap --> Outcome{Lookup result}
    Outcome -->|Single match| Jump[Open target location]
    Outcome -->|Multiple matches| Picker[Choose Destination sheet]
    Outcome -->|No match| Alert[Read reason in alert]
```

1. Open a folder or repository. The sidebar lists discovered Xcode targets, schemes, Swift package pins, and CocoaPods dependencies under **Project**, and active Apple frameworks under **Frameworks**.
2. Select a Swift, Objective-C, C, C++, Metal, or configuration file to read line-numbered source colored by the [reader theme](reader-themes.md).
3. Tap **Outline** in the toolbar on supported source files to view a nested tree of types and members. Tap any row to jump to its declaration, or tap its info button (`i`) to open **Symbol Details** showing its signature, doc comment, type hierarchy, call hierarchy, and workspace references.
4. Tap **Symbols** in the toolbar to search declarations across the workspace by exact, prefix, or substring match.
5. Tap an identifier or macro in the code view to jump to its definition. When one declaration matches, it opens directly (in the second pane when [Split View](split-view.md) is active). When several declarations match, the **Choose Destination** sheet lists every candidate.

## Reading upstream Swift source

The first tap on a supported external type downloads a file from Swift or Swift Foundation at `swift-6.2-RELEASE`. Reopening that file uses the offline copy. The header identifies the upstream version, which can differ from the project toolchain. For `Int` and `UInt`, **Source template** identifies the shared integer generator input. The app displays that file as text and never runs the generator.

## When things go wrong

- The reader checks selected Swift and Foundation names against pinned upstream source. Other unresolved names may offer Apple documentation links for imported modules. These links are suggestions and may lead to a missing page.
- Multiple matches never guess; pick the intended target from **Choose Destination** or tap **Cancel**.

## Limits today

Navigation uses a token index. Dynamic dispatch and complex types can remain unresolved. The Project section includes workspace references, Swift package manifests and build settings files. [Navigate Swift and Apple code](../course/09-navigate-swift-and-apple-code.md)
