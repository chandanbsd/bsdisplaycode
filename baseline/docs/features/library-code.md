# Read code from .NET and packages
covers: opening a definition that lives in .NET, ASP.NET Core, a package or a DLL, and choosing whether it may be decompiled

## What it is and why

**Go to Definition** also works for names whose code is outside your project. The reader shows the author's original source when it can get it, rebuilt C# (decompiled) when that is allowed, and otherwise the type's signatures.

## Who can use it

Anyone viewing C# in an open folder or repository. Decompiled code needs your agreement and a package that declares an open-source license.

## What a person can do

```mermaid
flowchart TD
    Tap[Go to Definition on a library name] --> Source{Original source available?}
    Source -->|Yes| Original[Read original source]
    Source -->|No| Can{Can it be decompiled?}
    Can -->|Not asked yet| Ask[Decompile Libraries alert]
    Ask -->|I Accept| Decompiled[Read decompiled code]
    Ask -->|Don't Decompile| Signatures[Read signatures]
    Can -->|Allowed| Decompiled
    Can -->|No| Signatures
```

1. Activate a name and choose **Go to Definition**. The file opens like any other, with line numbers and theme colors. In [Split View](split-view.md) it opens in the second pane.
2. Read the header under the file name. It gives the assembly and version, and one of these labels.

   | Label | What you are reading |
   | --- | --- |
   | Original source | The author's file. |
   | Decompiled | C# rebuilt from the compiled library. |
   | Signatures only | Declarations without method bodies. |
   | Signatures only · not open source | The package declares no open-source license. |
   | Signatures only · author opted out | The library is marked to be left alone by decompilers. |
   | Signatures only · decompiling off | You declined, or decompiling is switched off. |

3. The first time decompiled code is the only way to show something in a repository or folder, the **Decompile Libraries?** alert asks you to confirm that you have permission. **I Accept** shows the code. **Don't Decompile** shows signatures. The answer is remembered for that repository or folder.
4. Change your mind in the **Decompiling** menu, the curly braces button in the toolbar. **Decompile External Code** is the switch for the whole app and starts on. With a project open, you can also pick **Ask Before Decompiling**, **Allowed** or **Not Allowed** for it. The next lookup uses the new choice.
5. Follow names inside a library file the same way, and use **Back** to return.

## When things go wrong

- A .NET name that opens as signatures may mean the .NET packs are not downloaded yet. See [package downloads](package-downloads.md), then look the name up again.
- If the alert says packages are missing or still downloading, wait for the download to finish or retry it.
- If a name cannot be resolved inside a library file, use **Back** and continue from your own source.

## Limits today

Library files are not listed in the sidebar, so you reach them by following names. Original source depends on what the author published, and fetching it needs a connection the first time. [Read library code in the course](../course/08-read-library-code.md)
