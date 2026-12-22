# Framework rules
covers: inspecting built-in Apple framework packs, jumping from literal framework calls to workspace resources, and importing or removing custom JSON rule packs

## What it is and why

Modern apps connect code to resources through framework calls such as `Image("Logo")`, `Color("Accent")`, `UIImage(named: "Hero")`, `NSLocalizedString("title")`, or `NSPersistentContainer(name: "Model")`. Declarative framework rule packs map those literal calls to matching files in the workspace without running any scripts.

## Who can use it

Anyone using Code Reader. Built-in packs are active automatically when their frameworks are detected, and anyone can import custom JSON rule packs from Files.

## What a person can do

```mermaid
flowchart LR
    Code[Tap literal framework call] --> Match{Matches workspace files?}
    Match -->|One file| Open[Open target resource]
    Match -->|Multiple files| Sheet[Choose Destination sheet]
    Match -->|No match or computed value| Alert[Read reason in alert]
    Toolbar[Tap Rules button] --> Manage[Inspect built-in and imported packs]
    Manage --> Import[Import Rule Pack JSON]
    Manage --> Remove[Swipe to remove imported pack]
```

1. Tap a supported literal call in Swift or Objective-C (for example, `Image("Logo")`). Matching asset catalogs, storyboards, localization files, or Core Data models open directly, or appear in **Choose Destination** when multiple files match.
2. Tap **Rules** in the toolbar to open **Framework Rules**. Built-in Apple packs (`SwiftUI`, `UIKit`, `AppKit`, `Foundation`, `Core Data & SwiftData`) show their rule counts.
3. Tap **Import Rule Pack (JSON)** to pick a declarative JSON pack from Files. Validated packs are saved on the device and applied immediately.
4. Swipe left on an imported pack and tap **Remove** to delete it. Built-in packs cannot be removed.

## When things go wrong

- If a call's argument is computed or interpolated (for example, `Image(name)`), an alert explains that it cannot be resolved because the argument is not a string literal.
- Invalid JSON packs—or packs containing disallowed characters, network URLs, absolute paths, or `..` path traversal—are rejected with a **Rule Pack Error** alert.

## Limits today

Rules are strictly data-only JSON (schema version 1) and never execute scripts, access the network, or resolve files outside the open workspace. [Preview Apple resources and framework rules](../course/10-preview-apple-resources-and-rules.md)
