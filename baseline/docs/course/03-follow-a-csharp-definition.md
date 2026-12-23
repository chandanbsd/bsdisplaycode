# Follow a C# definition
covers: resolving a C# symbol from the source view to a declaration in the workspace, across its projects, and returning with Back

## The flow

```mermaid
flowchart LR
    Parse[Roslyn syntax spans] --> Links[Attributed UIKit text with symbol links]
    Links --> Offset[Original UTF-16 offset]
    Offset --> Inputs[Find project, project references and packages on disk]
    Inputs --> Semantic[Resolve symbol with Roslyn]
    Semantic -->|Declared in the workspace| Location[Relative file path and source offset]
    Semantic -->|Declared outside it| Library[Library code, chapter 8]
    Location --> Mode{Split View active?}
    Mode -->|No| Page[Display declaration and save caller]
    Page --> Back[Back restores caller offset]
    Mode -->|Yes| Second[Display declaration and save previous second pane if present]
```

Highlighting is syntax-driven. The active project and compilation are assembled when the reader follows a symbol. [Architecture flow](../architecture/README.md#jump-to-a-definition-c-and-non-c)

## Walkthrough

1. The AOT `reader_highlight` export parses source into Roslyn syntax tokens and trivia. It emits ranges named by syntax role and marks simple-name identifiers as links. A link looks like its role, with no underline or link color. [Choose a reader theme](05-choose-a-reader-theme.md) covers the roles and colors. Swift passes those UTF-16 spans to UIKit as `NSRange` values. The link keeps its source offset even though the view inserts line numbers later. [AOT exports](../../../Native/Semantics/Exports.cs), [code view](../../../App/Views/Reading/CodeTextView.swift)
2. The text delegate handles `reader-symbol` links and invokes **Go to Definition**. The reader actor passes the workspace root, absolute file path, bundled reference directory, package cache, 32-bit source offset and decompiling mode to `reader_resolve`, another AOT export callable via the C ABI. The call can block, so Swift runs it on a global queue. [Code view](../../../App/Views/Reading/CodeTextView.swift), [reader actor](../../../App/Model/ReaderModel.swift), [PackageDownloads](../../../App/Services/CSharpAnalyzer.swift), [bridge declaration](../../../Native/ReaderBridge.h)
3. The managed workspace finds `.csproj` and `.cs` files in the workspace. For a file in several projects it chooses the deepest project directory, with a tie reported as ambiguous. With no matching project, it compiles loose source. Loose source uses all discovered C# files when the workspace has no projects and only the selected file when projects exist. [Managed workspace](../../../Native/Semantics/SourceWorkspace.cs)
4. The project reader applies supported XML properties and items. It uses the nearest `Directory.Build.props` and `Directory.Build.targets` inside the workspace, starts from Debug and AnyCPU, and chooses `TargetFramework` or the first entry of `TargetFrameworks`. It handles basic property expansion and conditions, compile membership, defines, language version, global usings, implicit usings, project references, package references with central versions, the ASP.NET Core framework reference and local assembly hint paths. The compiler follows project references transitively, adds each source project as a Roslyn compilation reference, and reads metadata from the bundled references, the packages already on disk and workspace DLLs. [Project XML reader](../../../Native/Semantics/SourceProject.cs), [managed workspace](../../../Native/Semantics/SourceWorkspace.cs)
5. A Roslyn semantic model binds simple names. At a call site the resolver binds the complete invocation expression, which lets Roslyn select the invoked overload.

   ```csharp
   if (expression.Parent is InvocationExpressionSyntax call && call.Expression == expression)
   {
       var info = model.GetSymbolInfo(call);
       // Inside external code, members the file can't legally see still have one clear target.
       symbol = info.Symbol ?? (info.CandidateReason == CandidateReason.Inaccessible
           ? info.CandidateSymbols.FirstOrDefault() : null);
   }
   ```

   It finds a source location on the original definition, which may be in another project of the workspace. Swift checks that the relative path is in the visible workspace and reads it. A symbol with no such location goes on to [library code](08-read-library-code.md). UIKit scrolls the destination line into view. In single-pane mode, the model records the caller's offset for **Back**. In Split View, the declaration opens in the second pane regardless of where the reader activates the link, and the model saves the previous contents of that pane when present. **Back** removes the appropriate history entry after the prior location is readable again. [Managed workspace](../../../Native/Semantics/SourceWorkspace.cs), [reader model](../../../App/Model/ReaderModel.swift), [code view](../../../App/Views/Reading/CodeTextView.swift)

## Alternatives and why this one

- A name search could use the syntax tree alone. **Inferred** rationale for semantic binding is that the compiler can use type and call-site information to distinguish candidates with the same name. [Semantic resolver](../../../Native/Semantics/SourceWorkspace.cs)

## Pitfalls and failure modes

- Same-folder project ambiguity, circular project references and unresolved symbols produce specific alerts. A missing package, project setting or assembly can prevent the semantic model from binding a name, and the alert says so when packages are missing. During a download the alert also suggests trying again. [Managed workspace](../../../Native/Semantics/SourceWorkspace.cs), [AOT exports](../../../Native/Semantics/Exports.cs)
- The visible file index is an additional destination check. For instance, C# files hidden by Swift's file enumeration cannot be opened by a jump. A failed jump leaves the current page and history in place. [Swift workspace](../../../App/Model/SourceWorkspace.swift), [reader model](../../../App/Model/ReaderModel.swift)
- Compilations and their caches live for one lookup, while downloaded packages stay on disk. Project evaluation uses a bounded subset of MSBuild XML, and syntax highlighting runs with default parse options. [AOT exports](../../../Native/Semantics/Exports.cs), [project reader](../../../Native/Semantics/SourceProject.cs)

## Practice

- Follow the call-site binding for two overloads of a method and trace which span comes back. Expected outcome is the declaration of the overload Roslyn binds for the invocation.
- Trace a call on an interface-typed receiver. Expected outcome is the bound interface declaration when its source is in the workspace.
- Trace a call into a referenced project's method. Expected outcome is its declaration in that project's file and the caller saved for **Back**.
