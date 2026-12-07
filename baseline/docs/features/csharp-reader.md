# Read and navigate C#
covers: reading line-numbered C# files, jumping to an available definition, and returning to the prior location

## What it is and why

The C# reader displays selectable source with line numbers and syntax colors from the chosen [reader theme](reader-themes.md). Use a symbol link to look up an available source declaration in the open folder or repository.

## Who can use it

Anyone viewing a C# file in an open workspace. A definition jump needs enough available source and reference information to resolve the symbol.

## What a person can do

```mermaid
flowchart LR
    Select[Select a C# file] --> Read[Read numbered and highlighted source]
    Read --> Symbol[Activate a symbol]
    Symbol --> Resolve{Source definition available?}
    Resolve -->|Yes| Definition[Read the declaration]
    Definition --> Back[Back to caller]
    Resolve -->|No| Alert[Read the alert and continue]
```

1. Select a `.cs` file to read it. The view shows line numbers. Names that can be looked up are tappable and carry no underline or link color.
2. Activate a name for **Go to Definition**. When the lookup succeeds, Code Reader opens the file containing the declaration and highlights the destination line.
3. Tap **Back** to return to the calling location.

## When things go wrong

A symbol may be unresolved, tied to ambiguous project membership, or defined in an assembly whose source is outside the workspace. The alert reports the failure and leaves the current reading page available. Use the file sidebar to continue browsing.

## Limits today

Lookups use a subset of C# project settings and the source and reference files available to the workspace. Definitions whose source is unavailable cannot be opened from the reader. [Follow a C# definition](../course/03-follow-a-csharp-definition.md)
