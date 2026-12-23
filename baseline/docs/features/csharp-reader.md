# Read and navigate C#
covers: reading line-numbered C# files, jumping to an available definition, and returning to the prior location

## What it is and why

The C# reader displays selectable source with line numbers and syntax colors from the chosen [reader theme](reader-themes.md). Use a symbol link to look up its declaration, in any project of the open folder or repository, or in [library code](library-code.md).

## Who can use it

Anyone viewing a C# file in an open workspace. A definition jump needs enough available source and reference information to resolve the symbol.

## What a person can do

```mermaid
flowchart LR
    Select[Select a C# file] --> Read[Read numbered and highlighted source]
    Read --> Symbol[Tap a name]
    Symbol --> Resolve{Where is it declared?}
    Resolve -->|In the workspace| Mode{Split View active?}
    Resolve -->|In .NET or a package| Library[Library code]
    Library --> Mode
    Mode -->|No| Definition[Read the declaration in the main pane]
    Definition --> Back[Back to caller]
    Mode -->|Yes| Second[Read the declaration in the second pane]
    Resolve -->|Not resolved| Alert[Read the alert and continue]
```

1. Select a `.cs` file to read it. Names that can be looked up look like the rest of the code, without an underline.
2. Tap a name for **Go to Definition**. When the lookup succeeds, Code Reader opens the file containing the declaration and highlights the destination line. A lookup can take a few seconds while original source is fetched.
3. In single-pane mode, tap **Back** to return to the calling location. In [Split View](split-view.md), definitions open in the second pane. Its **Back** button returns to the location previously displayed in that pane when one is available.

## When things go wrong

A symbol may be unresolved or tied to ambiguous project membership. The alert reports the failure and leaves the current reading page available. If it says packages are missing or still downloading, check [package downloads](package-downloads.md). Use the file sidebar to continue browsing.

## Limits today

Lookups use a subset of C# project settings, and code made by source generators is not produced. C# files have no **Outline**, and **Symbols** does not include them. [Follow a C# definition](../course/03-follow-a-csharp-definition.md)
