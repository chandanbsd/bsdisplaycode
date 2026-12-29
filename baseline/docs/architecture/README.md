# Architecture
covers: how Code Reader is built: sessions and shared services, the language package with its index and resolvers, the native C and C# libraries, storage, and the flows for opening workspaces, mirroring Git branches, following names in C#, Swift, C-family, Java, Python, Rust and Go, downloading library source, previewing resources, applying framework rules, reading in one or two panes and asking a language model about code

## What the system is

Code Reader (installed as BS Display Code, Apache 2.0) is a native, read-only iPad app for browsing source from a Files folder or a public Git repository. It follows names in C#, Swift, Objective-C, C, C++, Metal, Java, Python, Rust, Go, Elixir and Lua, renders Markdown, previews Apple resources and shows project files as text. When the reader turns it on, a language model of their choice answers questions about the code. There is no backend.

- **SwiftUI** draws the windows. **UIKit** draws code and Markdown source, and **WebKit** draws rendered Markdown.
- **`ReaderIntelligence`**, a local Swift package, holds the language registry, lexers, indexers, resolvers, manifest parsers, framework rules and library downloads for everything except C#.
- **`ReaderAssistant`**, a second library in the same package, puts questions about code to language models. It speaks two HTTP formats, OpenAI's chat completions and Anthropic's Messages, and uses Apple's `FoundationModels` for the model on the iPad.
- **`ReaderSemantics`**, a C# library compiled ahead of time (Native AOT), uses Roslyn for C# colors and definitions, NuGet libraries to choose packages and `ICSharpCode.Decompiler` to rebuild code.
- **libgit2** and **cmark-gfm**, behind a small C bridge, handle Git and Markdown.

Framework rules are data that never runs, by [ADR 0001](../../adr/0001-framework-rules-are-versioned-data.md). Source code leaves the iPad only when the reader asks, by [ADR 0002](../../adr/0002-source-leaves-only-when-asked.md). The other choices have no ADR.

## Big picture

```mermaid
flowchart LR
    Reader[Reader] -->|Browses, searches and navigates| App[Code Reader]
    Files[Files provider] -->|Folder or JSON rule pack| App
    Git[Public Git remote] -->|Anonymous HTTPS clone and fetch| App
    NuGet[nuget.org] -->|.NET packs and packages| App
    Symbols[Microsoft and NuGet symbol servers, source hosts] -->|Symbols and original C# source| App
    Maven[Maven Central] -->|Java source archives| App
    PyPI[PyPI] -->|Pinned Python packages| App
    Crates[crates.io and static.rust-lang.org] -->|Locked Rust crates and the standard library| App
    GoServers[proxy.golang.org, sum.golang.org, dl.google.com] -->|Required Go modules, checksums and the standard library| App
    Hex[repo.hex.pm, builds.hex.pm, hex.pm] -->|Locked Elixir packages and the standard library| App
    GitHub[raw.githubusercontent.com] -->|Pinned Swift, CPython and typeshed files| App
    App <-->|Questions with code, answers and lookups| Models[Model provider or the reader's own server]
    App <-->|Questions with code, answers| Apple[Apple's model on the iPad]
    App -->|Web, mail and documentation links| OS[System URL handler]
```

```mermaid
flowchart LR
    subgraph App["BSDisplayCode.app"]
        UI[Swift app: views, model, services]
        RI[ReaderIntelligence Swift library]
        RA[ReaderAssistant Swift library]
        CLib[C bridge with static libgit2 and cmark-gfm]
        Semantics[ReaderSemantics.framework]
        References[Bundled .NET 10 and ASP.NET Core 10 reference assemblies]
        UI -->|Swift API| RI
        UI -->|Questions| RA
        RA -->|Lookups in the project| UI
        UI -->|C calls| CLib
        CLib -->|Which files to export?| UI
        UI -->|C calls, JSON results| Semantics
        Semantics -->|Progress callback| UI
        Semantics -->|Reads metadata| References
    end
    Git[Public Git remote] <-->|HTTPS| CLib
    Net1[nuget.org, symbol servers, source hosts] -->|HTTPS| Semantics
    Net2[Maven Central, PyPI, raw.githubusercontent.com, Rust, Go and Hex servers] -->|HTTPS| RI
    Net3[Model provider or own server] <-->|HTTPS, or HTTP on the local network| RA
    UI --> Defaults[(User defaults)]
    UI --> Keychain[(Keychain: API keys)]
    RA --> Chats[(Application Support / Conversations)]
    CLib --> Repositories[(Application Support / Repositories)]
    Semantics --> Packages[(Application Support / Packages)]
    RI --> Sources[(Application Support / JavaSources, PythonSources, SwiftStdlib, RustSources, GoSources, ElixirSources, FrameworkRules)]
    RI --> Indexes[(Caches / Indexes)]
```

## Components

### Who owns what

```mermaid
flowchart TD
    AppStruct[CodeReaderApp] --> Services[ReaderServices, one for the app]
    AppStruct --> Screen[ReaderScreen, one for each window]
    Screen --> Model[ReaderModel]
    Model --> Session[WorkspaceSession, one for each open workspace]
    Model --> Panes[Main and second PaneHistory]
    Session --> Intel[WorkspaceIntelligence]
    Session --> Chat[AssistantSession]
    Intel --> Index[WorkspaceIndex]
    Services --> Library[RepositoryLibrary]
    Services --> CSharp[CSharpAnalyzer]
    Services --> Rules[FrameworkRuleStore]
    Services --> Stores[Java, Python, Swift, Rust, Go and Elixir source stores]
    Services --> Settings[AssistantSettings with ProviderKeys]
    Services --> Saved[ConversationStore]
    Services --> Network[NetworkTransport]
    Model -.uses.-> Services
    Session -.uses.-> CSharp
    Intel -.uses.-> Rules
    Intel -.uses.-> Stores
    Chat -.uses.-> Settings
    Chat -.uses.-> Saved
    Chat -.uses.-> Network
    Chat -.uses.-> Intel
```

Every window shares one `ReaderServices`, so two windows never write the same files at once. Everything known about one open workspace lives in its `WorkspaceSession`. Opening another workspace makes a new session, so a late result can only reach the one it was started for. Both reasons are in the comments of [ReaderServices](../../../App/Services/ReaderServices.swift) and [WorkspaceSession](../../../App/Model/WorkspaceSession.swift).

### The app

| Module | Responsibility |
| --- | --- |
| [Model](../../../App/Model/ReaderModel.swift) | `ReaderModel` is the state of one window and runs one user action at a time. [`WorkspaceSession`](../../../App/Model/WorkspaceSession.swift) holds the file tree, project overview and downloads of one workspace. [`PaneHistory`](../../../App/Model/ReadingPane.swift) is one pane and its way back. |
| [Workspace and files](../../../App/Model/SourceWorkspace.swift) | An open folder or Git snapshot and its file list. [`SourceFile`](../../../App/Model/SourceFile.swift) is a workspace file, or external code with a note of where it came from. |
| [Repository library](../../../App/Services/RepositoryLibrary.swift) | Saved repositories, branches and snapshots, through [`GitRepository`](../../../App/Services/GitRepository.swift), which wraps the C bridge. |
| [C# analyzer](../../../App/Services/CSharpAnalyzer.swift) | Highlighting, definitions and package downloads through `ReaderSemantics`. |
| [Source reader](../../../App/Services/SourceReader.swift) | Turns a location into a page: text, highlights and rendered Markdown. |
| [Decompiling permission](../../../App/Services/DecompilingPermission.swift) | The app-wide switch and the answer for each workspace. |
| [Assistant session](../../../App/Model/AssistantSession.swift) | The conversations about one workspace and the one in the chat panel: which code goes along, what has to be agreed to first, and the answer being written. |
| [Assistant settings](../../../App/Services/Assistant/AssistantSettings.swift) | Whether models may be asked, in which workspaces, the providers and the chosen model. [`ProviderKeys`](../../../App/Services/Assistant/ProviderKeys.swift) keeps their API keys in the Keychain. |
| [Project lookups](../../../App/Services/Assistant/ProjectLookups.swift) | Reads the open workspace and its library code for a model, through the C# analyzer and `WorkspaceIntelligence`. |
| [Storage directories](../../../App/Services/StorageDirectory.swift) | Names every folder the app writes and keeps it out of backups. |
| [Screen](../../../App/Views/ReaderScreen.swift), [toolbar](../../../App/Views/ReaderToolbar.swift), [dialogs](../../../App/Views/ReaderDialogs.swift), [status bar](../../../App/Views/StatusBar.swift) | One window: sidebar beside the reading area, its buttons, its alerts and what it is busy with. The screen closes the sidebar when the chat needs its room. |
| [Sidebar](../../../App/Views/Sidebar/WorkspaceSidebar.swift) | The library, or the open workspace's Java, Apple, Python, Rust, Go, Elixir and Lua projects, frameworks and files. |
| [Reading views](../../../App/Views/Reading/ReadingArea.swift) | One or two panes with [code](../../../App/Views/Reading/CodeTextView.swift), [Markdown](../../../App/Views/Reading/MarkdownView.swift) or a [resource preview](../../../App/Views/Reading/ResourcePreviewView.swift), and the chat beside or over them. |
| [Chat panel](../../../App/Views/Assistant/ChatPanel.swift) | The conversation, the question field and the list of saved conversations. [`AnswerText`](../../../App/Views/Assistant/AnswerText.swift) draws a model's Markdown without a web view. |
| [Settings](../../../App/Views/Settings/SettingsView.swift) | The switch for AI features, providers with their [editor](../../../App/Views/Settings/ProviderEditor.swift), the open workspace and conversation history. |
| [Sheets](../../../App/Views/Sheets/SymbolSearchSheet.swift) | Clone, branches, outline, symbol search and details, candidates, documentation and framework rules. |
| [Themes](../../../App/Views/ReaderTheme.swift) | The four choices and the color of each syntax role. |

### The language package

| Module | Responsibility |
| --- | --- |
| [Languages](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/BuiltInLanguages.swift) | The 62 formats the app knows, which files and folders of a project count (any other text is listed too, without colors), and a `LanguageProvider` for each language it analyzes. |
| [Workspace](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIntelligence.swift) | `WorkspaceIntelligence` answers questions about one workspace. [`WorkspaceIndexBuilder`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIndexBuilder.swift) reads it once into an index and a [`ProjectOverview`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/ProjectOverview.swift). [`WorkspaceDirectory`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceDirectory.swift) lists and decodes files. |
| [Index](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/WorkspaceIndex.swift) | `WorkspaceIndex` stores files and symbols in a [`SymbolTable`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/SymbolTable.swift) and passes each question to the [`SymbolResolver`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/SymbolResolver.swift) of the language. |
| Resolvers | [`JavaResolver`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaResolver.swift), [`PythonResolver`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonResolver.swift), [`RustResolver`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustResolver.swift), [`GoResolver`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoResolver.swift), and [`NameResolver`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/NameResolver.swift) for Swift, C-family and Metal. Rust and Go names also depend on which module or package a file is in, which [`RustModuleGraph`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustModuleGraph.swift) and [`GoPackageGraph`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoPackageGraph.swift) work out. |
| [Swift](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftIndexer.swift), [C-family](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/CFamily/CFamilyIndexer.swift), [Java](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaIndexer.swift), [Python](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonIndexer.swift), [Rust](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustIndexer.swift), [Go](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoIndexer.swift) | A lexer, a highlighter and an indexer for each language. |
| [Apple](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Apple/AppleProjectParsers.swift), [Maven](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/MavenPomParser.swift), [Gradle](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/GradleParser.swift), [Python](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonProjectParsers.swift), [Cargo](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/CargoParser.swift) and [Go](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoModule.swift) manifests | Read project files as data. Nothing in them runs. |
| [Frameworks](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRuleEngine.swift) | Rule packs, their validation and storage. [`FrameworkRelationNavigator`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRelationNavigator.swift) follows relation rules in Python, Rust and Go through each language's [`FrameworkResolver`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkResolver.swift), and [`JavaRelationships`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaRelationships.swift) reads annotations. |
| Library sources | [Java](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaSourceStore.swift), [Python](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonSourceStore.swift), [Swift](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftSourceStore.swift), [Rust](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustSourceStore.swift) and [Go](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoSourceStore.swift) stores over one [HTTPS transport](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceTransport.swift) and bounded [ZIP](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/ZipArchive.swift) and [tar.gz](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/TarGzArchive.swift) readers. Rust and Go keep their libraries in a shared [`SourceArchiveStore`](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceArchiveStore.swift). |
| [Highlighting](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Highlighting/HighlightSpan.swift) | The `SyntaxRole` and `HighlightSpan` every highlighter produces, and highlighters for configuration formats. |

### The assistant library

`ReaderAssistant` knows nothing about languages or the app.

| Module | Responsibility |
| --- | --- |
| [Question runner](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/QuestionRunner.swift) | Puts one question to a model and answers its lookups until there is an answer. |
| [Conversation](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/Conversation.swift) | What a conversation is about, its exchanges and the code that went along. [`ConversationStore`](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/ConversationStore.swift) saves it. |
| [Question prompt](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/QuestionPrompt.swift) | Words the request. `ContextBudget` divides the room a model has. |
| [Code excerpt](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/CodeExcerpt.swift), [anchor](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/CodeAnchor.swift), [numbered source](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/NumberedSource.swift) | The lines that are sent, finding them again after an edit, and telling a line number from code in the view. |
| [Code lookups](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/CodeLookups.swift), [secret files](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/SecretFiles.swift) | The three tools a model gets, and the file names it may not read. |
| [OpenAI](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/OpenAIClient.swift), [Anthropic](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/AnthropicClient.swift) and [on-device](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/OnDeviceClient.swift) clients | One `ChatModel` for each way to reach a model. |
| [Transport](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ChatTransport.swift), [address](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ProviderAddress.swift), [errors](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ModelError.swift) | Streams answers over HTTP, checks where a request may go, and puts failures into words. |

### The native libraries

| Module | Responsibility |
| --- | --- |
| [C bridge](../../../Native/Git/ReaderGit.c) | Clones, fetches and exports with libgit2, and renders Markdown with cmark-gfm. |
| [Exports](../../../Native/Semantics/Exports.cs) | The C entry points of `ReaderSemantics`. Each turns every failure into an answer. |
| [Highlighter](../../../Native/Semantics/Highlighter.cs) | Colors C# from its syntax. |
| [Source workspace](../../../Native/Semantics/SourceWorkspace.cs) and [project reader](../../../Native/Semantics/SourceProject.cs) | Evaluate `.csproj` files as data, compile what a lookup needs and bind the name. |
| [Restore](../../../Native/Semantics/Restore.cs), [package store](../../../Native/Semantics/PackageStore.cs), [package](../../../Native/Semantics/Package.cs) | Choose, download and unpack NuGet packages, and pick their assemblies for a framework. |
| [External source](../../../Native/Semantics/ExternalSource.cs), [Source Link](../../../Native/Semantics/SourceLink.cs), [licenses](../../../Native/Semantics/Licenses.cs), [decompiler](../../../Native/Semantics/Decompiler.cs), [signatures](../../../Native/Semantics/Signatures.cs) | Show C# from outside the workspace: published source, decompiled code or signatures. |

### Direction of dependencies

The app depends on `ReaderIntelligence`, `ReaderAssistant` and [ReaderBridge.h](../../../Native/ReaderBridge.h). None of them knows the app, and they do not call each other. `ReaderAssistant` reads a project only through its `CodeLookups` protocol, which the app implements in `ProjectLookups`. Native code calls back only through function pointers that the app passes in. The package's [manifest](../../../Packages/ReaderIntelligence/Package.swift) has no dependencies, and its sources import only `Foundation`, `CryptoKit`, `Compression` and `FoundationModels`, so an app type in it would not compile.

### Where work runs

| Work | Runs on |
| --- | --- |
| Views, `ReaderModel`, `WorkspaceSession`, `AssistantSession` and the loop of `QuestionRunner` | The main actor |
| A model's reply | A task for each request, which ends when nobody listens any more |
| Saved conversations | The `ConversationStore` actor |
| Reading and highlighting a page | The `SourceReader` actor |
| Git and snapshots | `RepositoryLibrary`, an actor on its own serial queue, because Git blocks as long as the network does |
| C# definitions and downloads | Global dispatch queues, because the native calls block |
| Indexing | Up to four files at a time in a task group |
| Questions about names | The `WorkspaceIntelligence` and `WorkspaceIndex` actors |

## Key flows

### Open a folder

```mermaid
sequenceDiagram
    actor Reader
    participant Screen as ReaderScreen
    participant Model as ReaderModel
    participant Workspace as SourceWorkspace
    participant Source as SourceReader
    participant Session as WorkspaceSession
    Reader->>Screen: Choose a folder in Files
    Screen->>Model: openFolder(url)
    Model->>Workspace: Hold folder access and list readable files
    Model->>Source: Read README.md or the first file
    Source-->>Model: First page
    Model->>Session: Create for this workspace, close the last one
    Model-->>Screen: File tree and page
    Model->>Session: start()
    par Beside reading
        Session->>Session: Download C# packages
    and
        Session->>Session: Index, then publish the project overview
    end
```

The first page is read before anything changes, so a workspace that fails to open leaves the last one on screen. [Reader model](../../../App/Model/ReaderModel.swift)

### Clone, open, switch, or pull a repository

```mermaid
sequenceDiagram
    actor Reader
    participant Model as ReaderModel
    participant Library as RepositoryLibrary
    participant Git as libgit2 bridge
    participant Disk as Repositories folder
    Reader->>Model: Clone, open, switch branch, or Pull
    alt Clone a new remote
        Library->>Git: Clone bare over HTTPS
        Library->>Git: Choose the default branch and its commit
    else Pull
        Library->>Git: Fetch, then resolve the current branch
    else Switch
        Library->>Disk: Use the commit the branch was read at
        Note over Library,Git: A branch not opened before resolves its fetched ref
    end
    opt Snapshot missing or from an older export format
        Library->>Git: Export the commit's readable files
        Library->>Disk: Move the finished files into Snapshots
    end
    opt Clone, switch or Pull
        Library->>Disk: Write Repository.json
    end
    opt Switch or Pull
        Library->>Disk: Delete snapshots that no branch uses
    end
    Library-->>Model: Workspace
    Model->>Model: Show it in a new session
```

A Pull that finds no new commit keeps the session, shows **Up to date** and starts the package download again. [Repository library](../../../App/Services/RepositoryLibrary.swift), [reader model](../../../App/Model/ReaderModel.swift)

### Index a workspace

```mermaid
sequenceDiagram
    participant Session as WorkspaceSession
    participant Intel as WorkspaceIntelligence
    participant Builder as WorkspaceIndexBuilder
    participant Index as WorkspaceIndex
    participant Disk as Caches / Indexes
    participant Rules as FrameworkRuleStore
    Session->>Intel: prepare()
    Intel->>Builder: build()
    Builder->>Builder: Read Apple, Maven, Gradle, Python, Cargo and Go manifests
    Builder->>Builder: Find saved source archives of declared Java releases
    Builder->>Index: Load the saved index of this workspace and revision
    Disk-->>Index: Files with their symbols, or nothing
    Builder->>Index: Set Java visibility, Python import roots, Cargo packages and Go modules
    Builder->>Index: Drop files that are gone
    par Up to four files at once
        Builder->>Builder: Lex and index one file with its provider
        Builder->>Index: Insert the result
    end
    opt Anything changed
        Index->>Disk: Save in one step
    end
    Builder->>Builder: Find Java, Rust and Go programs, and Java annotation relationships
    Builder-->>Intel: Index, overview and imports
    Intel->>Rules: Which rule packs apply, and what do framework functions return?
    Intel-->>Session: ProjectOverview
```

The files of a Git commit never change, so a file found in its saved index is not read again. A folder's files are read, and indexed again only when their SHA-256 differs. Questions asked during indexing wait for it to finish. The index holds 5,000 files. Downloaded libraries come last in the list, so a full index leaves them out first. The saved index is a series of compressed chunks of 32 files, because encoding it whole would take several times its memory. It replaces the last one in one step. [Index builder](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIndexBuilder.swift), [workspace index](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/WorkspaceIndex.swift), [saved index](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/PersistedWorkspaceIndex.swift)

### Download what a C# workspace depends on

```mermaid
sequenceDiagram
    participant Session as WorkspaceSession
    participant Swift as CSharpAnalyzer
    participant Restore as reader_restore
    participant Store as PackageStore
    participant NuGet as nuget.org
    participant Disk as Packages folder
    Session->>Swift: downloadPackages(for: workspace)
    Swift->>Restore: Root, reference assemblies, cache, progress callback
    alt No C# files
        Restore-->>Swift: No failures
    else C# files
        Restore->>Restore: Read projects and follow project references
        loop Each pack or package, at most four at once
            Restore->>Store: Fetch a version range
            opt The wanted version is not on disk
                Store->>NuGet: Version list, then the package
                Store->>Disk: Unpack manifest, assemblies and symbols
            end
            Restore-->>Session: Finished and total
        end
        Restore-->>Swift: Name and reason of each failure
    end
    Swift-->>Session: ready or incomplete
```

### Read Markdown

```mermaid
sequenceDiagram
    actor Reader
    participant Pane as ReadingPaneView
    participant Source as SourceReader
    participant Cmark as cmark-gfm
    participant Web as WKWebView
    participant Text as UITextView
    Reader->>Pane: Open a Markdown file
    Source->>Cmark: Parse with GitHub extensions
    Cmark-->>Source: HTML without the document's raw HTML
    Source->>Source: Give headings identifiers
    Source-->>Pane: Page with source and MarkdownDocument
    Pane->>Web: Load the HTML for Rendered
    Reader->>Pane: Choose Source
    Pane->>Text: Show the text
```

### Color a code page

```mermaid
sequenceDiagram
    actor Reader
    participant Source as SourceReader
    participant Roslyn as reader_highlight
    participant Registry as LanguageRegistry
    participant Pane as ReadingPaneView
    participant View as CodeTextView
    alt C#
        Source->>Roslyn: Source text
        Roslyn-->>Source: Spans as JSON
    else Swift, C-family, Metal, Java, Python, Rust, Go, Elixir, Lua, YAML, TOML, Dockerfiles, unit files
        Source->>Registry: The language's provider
        Registry-->>Source: Spans
    else Other configuration formats
        Source->>Registry: ConfigHighlighter
        Registry-->>Source: Spans, or none
    end
    Source-->>Pane: Page with spans
    Pane->>View: Page and code theme
    Reader->>Pane: Choose another theme
    Pane->>View: Same page, new colors
```

A span is an offset, a length, a `SyntaxRole` and whether it can be tapped. It has no color, so a theme change needs no new highlighting. Formats without a highlighter, such as `.csproj`, Gradle, Podfile, HTML, `go.sum` and page template files, show in the theme's text color. [Highlight span](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Highlighting/HighlightSpan.swift), [config highlighter](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Highlighting/ConfigHighlighter.swift)

### Follow a name

```mermaid
sequenceDiagram
    actor Reader
    participant Model as ReaderModel
    participant CSharp as CSharpAnalyzer
    participant Roslyn as reader_resolve
    participant Intel as WorkspaceIntelligence
    participant Index as WorkspaceIndex
    Reader->>Model: Go to Definition at a UTF-16 offset
    alt C# file
        Model->>CSharp: definition(at:in:of:)
        CSharp->>Roslyn: Paths, offset and decompiling mode
        alt Found
            Roslyn-->>Model: Path and offset, with external details for library code
        else Needs the waiver
            Roslyn-->>Model: Assembly and version
            Model-->>Reader: Decompile Libraries? alert
        end
    else Any other language
        Model->>Intel: destination(at:in:)
        Intel->>Intel: Does a framework rule apply?
        Intel->>Index: Otherwise ask the language's resolver
        Index-->>Intel: Resolved, ambiguous or unresolved
        Intel->>Intel: If unresolved, look outside the workspace
        Intel-->>Model: Destination
    end
    Model-->>Reader: A page, a list of candidates, documentation or a reason
```

A resolver never guesses. One declaration that fits is opened, several are listed in **Choose Destination**, and none gives a reason. [Symbol resolver](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/SymbolResolver.swift), [workspace intelligence](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceIntelligence.swift)

### Look outside the workspace for Java, Python and Swift

```mermaid
flowchart TD
    Name[Name the workspace does not declare] --> Lang{Language of the file}
    Lang -->|Java| JDK{Imported from java.* or a common java.lang type?}
    JDK -->|Yes| Oracle[Oracle documentation for the declared Java version]
    JDK -->|No| Reason[Reason in an alert]
    Lang -->|Python| Declared{Declared as a dependency?}
    Declared -->|Yes, one exact version| PyPI[Package source from PyPI]
    Declared -->|Yes, not pinned or conflicting| Reason
    Declared -->|No, standard library| CPython[CPython source, else a typeshed stub]
    Declared -->|Neither| Reason
    Lang -->|Swift| Catalog{In the catalog of open-source types?}
    Catalog -->|Yes| SwiftSource[Pinned Swift or swift-foundation file]
    SwiftSource -->|Download fails| Apple
    Catalog -->|No, Apple framework imported| Apple[Apple documentation links]
    Catalog -->|No| Reason
    Lang -->|C-family, Metal| Reason
```

Java library source is not on this path. It is downloaded on request and indexed with the workspace, so names lead into it like into any other file.

### Look outside the workspace for Rust and Go

```mermaid
flowchart TD
    Rust[Rust path such as serde::Serialize] --> Std{Standard library crate?}
    Std -->|Yes| Channel{Project states a release?}
    Channel -->|Yes| RustStd[rust-src from static.rust-lang.org]
    Channel -->|No, or a moving channel| Reason[Reason in an alert]
    Std -->|No| Locked{Declared, and fixed by Cargo.lock or an = requirement?}
    Locked -->|Yes| Crate[Crate from crates.io]
    Locked -->|No, or from a folder, another registry or Git| Reason
    Go[Go name such as net/http.Server.Close] --> Domain{Import path starts with a domain?}
    Domain -->|No| Version{Project states a Go version?}
    Version -->|Yes| GoStd[Source archive from dl.google.com]
    Version -->|No| Reason
    Domain -->|Yes| Required{Provided by a module that go.mod requires?}
    Required -->|Yes| Module[Module from proxy.golang.org]
    Required -->|No, or replaced by a folder| Reason
    RustStd & Crate & GoStd & Module --> Check{Matches its published checksum?}
    Check -->|No| Reason
    Check -->|Yes| Kept[Keep the source files, index them and open the declaration]
```

A source that `Cargo.toml` names for a crate, in the dependency or in `[patch]`, counts before what the lock file says. A name that a library takes from another crate or package is followed there under the same rules. A crate or a standard library is indexed whole, and a Go library one package at a time. Function bodies are left out of these indexes. [Rust source store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustSourceStore.swift), [Go source store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoSourceStore.swift)

### Download Java library source

```mermaid
sequenceDiagram
    actor Reader
    participant Session as WorkspaceSession
    participant Intel as WorkspaceIntelligence
    participant Store as JavaSourceStore
    participant Maven as Maven Central
    Reader->>Session: Download sources from Maven Central
    Session->>Intel: downloadJavaSources(release)
    Intel->>Store: download(release)
    Store->>Maven: artifact-version-sources.jar
    Maven-->>Store: ZIP archive
    Store->>Store: Unpack .java files beside the destination, then move them
    Intel->>Intel: prepare() again with the new files
    Intel-->>Session: New ProjectOverview
```

### Preview an Apple resource or property list

```mermaid
flowchart TD
    Open[Open a file] --> Check{Format has a preview?}
    Check -->|No| Code[CodeTextView]
    Check -->|Yes| Mode{Pane shows source?}
    Mode -->|Yes| Code
    Mode -->|No, the default| Kind{Format}
    Kind -->|Asset catalog| Asset[Colors and neighboring images]
    Kind -->|String catalog or .strings| Strings[Searchable keys and translations]
    Kind -->|Property list, entitlements, privacy manifest, .stringsdict| Plist[Collapsible tree]
```

### Show code from outside the workspace (C#)

```mermaid
flowchart TD
    Symbol[Symbol with no declaration in the workspace] --> Impl{Type found in the implementation assemblies?}
    Impl -->|No| Plain[Signatures only]
    Impl -->|Yes| Published{Published source found through the symbols?}
    Published -->|Yes| Original[Original source]
    Published -->|No| Reference{Reference assembly?}
    Reference -->|Yes| Plain
    Reference -->|No| License{Package declares an open-source license?}
    License -->|No| NoLicense[Signatures: not open source]
    License -->|Yes| Marked{Assembly carries SuppressIldasm?}
    Marked -->|Yes| OptOut[Signatures: author opted out]
    Marked -->|No| Mode{Decompiling mode}
    Mode -->|Never| Declined[Signatures: decompiling off]
    Mode -->|Ask| Waiver[Ask the reader]
    Mode -->|Allowed| Decompile{Decompiles?}
    Decompile -->|Yes| Decompiled[Decompiled code]
    Decompile -->|No| Plain
```

### Manage declarative framework rule packs

```mermaid
sequenceDiagram
    actor Reader
    participant View as FrameworkRulesView
    participant Model as ReaderModel
    participant Store as FrameworkRuleStore
    participant Session as WorkspaceSession
    Reader->>View: Import Rule Pack (JSON)
    View->>Model: importFrameworkRulePack(from: data)
    Model->>Store: importPack(from: data)
    Store->>Store: Decode, mark as imported and validate
    Store->>Store: Write the file, then use the new rules
    Model->>Session: updateFrameworks()
    Session->>Session: Overview with the packs that apply now
```

The store is shared, so an imported pack applies to every open workspace. The **Frameworks** list of another window changes when that workspace is indexed again. [Rule store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRuleStore.swift)

### Read in Split View

```mermaid
sequenceDiagram
    actor Reader
    participant Area as ReadingArea
    participant Model as ReaderModel
    participant Source as SourceReader
    Reader->>Model: Split View
    Model-->>Area: Main pane and an empty second pane
    Reader->>Model: Select a file or follow a link in either pane
    Model->>Source: Read the destination
    Source-->>Model: Page
    Model->>Model: Second PaneHistory keeps what it showed
    Model-->>Area: Same main pane, new second pane
    alt Back in the second pane
        Model->>Source: Read the last location again
        Model-->>Area: Page at its saved position
    else Make Main
        Model-->>Area: Panes swapped, both histories cleared
    else Close Split View
        Model-->>Area: Main pane only
    end
```

The panes sit side by side in landscape and stack in portrait, each with half of what the chat leaves. [Reading area](../../../App/Views/Reading/ReadingArea.swift)

### Ask a model about code

```mermaid
sequenceDiagram
    actor Reader
    participant Session as AssistantSession
    participant Runner as QuestionRunner
    participant Model as ChatModel
    participant Lookups as ProjectLookups
    participant Store as ConversationStore
    Reader->>Session: Line number, selection, or Ask in a pane's header
    Session-->>Reader: Chat panel with the code in question
    Reader->>Session: Question
    opt Something to agree to first
        Session-->>Reader: Send Code?
        Reader->>Session: Send
    end
    Session->>Runner: answer(conversation)
    loop Until the model answers, with at most ten lookups
        Runner->>Runner: Fit code and earlier messages into the model's room
        Runner->>Model: System text, messages and tools
        Model-->>Runner: Text as it is written, or lookups
        Runner-->>Session: The exchange so far
        opt Lookups
            Runner->>Lookups: Definition, names or a file
            Lookups-->>Runner: Numbered code, or a reason
        end
    end
    Session->>Store: Save, when history is on
```

Apple's model gets no lookups. The app checks the reader's permission again each time there is more of an answer, so turning AI off, removing the provider or changing its address stops it. [Assistant session](../../../App/Model/AssistantSession.swift), [question runner](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/QuestionRunner.swift)

### Agree to who gets the code

```mermaid
flowchart TD
    Ask[Question] --> On{AI on, for this workspace too?}
    On -->|No| Nothing[Nothing is sent]
    On -->|Yes| Where{Apple's model on the iPad?}
    Where -->|Yes| Run[Ask the model]
    Where -->|No| Secret{Does this provider get code for the first time from files that may hold secrets?}
    Secret -->|Yes| Warn[Add a warning that names these files and the provider]
    Secret -->|No| Known{Provider agreed to, at this address?}
    Warn --> Known
    Known -->|No| Name[Add who gets the code, with the host]
    Known -->|Yes| Local{Were the latest questions answered on the iPad?}
    Local -->|Yes| Leave[Add that all of the conversation leaves the iPad]
    Local -->|No| Any{Anything to agree to?}
    Name --> Any
    Leave --> Any
    Any -->|No| Run
    Any -->|Yes| Alert[One alert: Send Code?]
    Alert -->|Send| Run
    Alert -->|Cancel| Nothing
```

Each exchange keeps the address it was sent to. A request takes everything before it along, so what a provider gets for the first time is the code of the question and of every exchange after the last one sent to its address. The warning about secrets goes by that, and so comes once in a conversation for each provider, except in the case under [Known limits](#known-limits). That the conversation leaves the iPad is said only while no provider has its latest exchanges. One alert says everything, because an alert cannot follow right after another. The provider keeps the address that was agreed to, so a changed address needs a new answer. [ADR 0002](../../adr/0002-source-leaves-only-when-asked.md), [conversation](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/Conversation.swift), [provider](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ModelProvider.swift)

## Data

```mermaid
erDiagram
    REPOSITORY ||--|{ CACHED_REVISION : "remembers per branch"
    REPOSITORY ||--|{ SNAPSHOT : stores
    SNAPSHOT ||--|{ CACHED_REVISION : "holds files of"
    REPOSITORY {
        uuid id PK
        string remote
        string branch
        string revision
    }
    CACHED_REVISION {
        string branch
        string revision
    }
    SNAPSHOT {
        string revision
    }
```

```mermaid
erDiagram
    CONVERSATION ||--|| CODE_SUBJECT : "started about"
    CONVERSATION ||--|{ EXCHANGE : holds
    EXCHANGE ||--o{ CODE_PLACE : "brought along"
    CODE_PLACE ||--|| CODE_SUBJECT : "is about"
    EXCHANGE ||--o{ MODEL_MESSAGE : "got as replies"
    CODE_SUBJECT {
        string path
        string origin
        CodeAnchor anchor
        string selection
    }
    EXCHANGE {
        date date
        string question
        string answer
        string model
        bool wasSent
        url recipient
        string failure
    }
    CODE_PLACE {
        CodeExcerpt code
    }
```

The app writes these folders and keeps each out of device backups. Repositories, packages and library sources are shared by all windows.

| Folder | Holds | Written by |
| --- | --- | --- |
| `Application Support/Repositories/<uuid>/` | Bare clone in `Git/`, `Snapshots/<commit>/`, an `export-v6-<commit>` marker for each finished snapshot, and `Repository.json`, which is written last and makes the clone part of the library | [Repository library](../../../App/Services/RepositoryLibrary.swift) |
| `Application Support/Packages/` | C# cache: `packages/<id>/<version>/`, `partial/`, `symbols/`, `fetched/`, and `sources/`, the shown library files with JSON notes | [Package store](../../../Native/Semantics/PackageStore.cs), [Source Link](../../../Native/Semantics/SourceLink.cs), [external source](../../../Native/Semantics/ExternalSource.cs) |
| `Application Support/JavaSources/<sha256>/` | `.java` files of one release | [Java store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/JavaSourceStore.swift) |
| `Application Support/PythonSources/` | `cpython/<ref>/`, `typeshed/<commit>/` and `deps/<name>/<version>/` | [Python stores](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonSourceStore.swift) |
| `Application Support/RustSources/` | `crates/<name>/<version>/` and `toolchains/<release>/`, each with a `.library.json` written last | [Rust store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustSourceStore.swift), [archive store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceArchiveStore.swift) |
| `Application Support/GoSources/` | `modules/<path>/<version>/` and `std/go<version>/`, each with a `.library.json` written last | [Go store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Go/GoSourceStore.swift), [archive store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceArchiveStore.swift) |
| `Application Support/ElixirSources/` | `packages/<name>/<version>/` and `elixir/<version>/`, each with a `.library.json` written last | [Elixir store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Elixir/ElixirSourceStore.swift), [archive store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceArchiveStore.swift) |
| `Application Support/SwiftStdlib/` | Swift and swift-foundation files at one release tag | [Swift store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Swift/SwiftSourceStore.swift) |
| `Application Support/FrameworkRules/` | Imported rule packs, one JSON file each | [Rule store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRuleStore.swift) |
| `Application Support/Conversations/<hash>/` | One JSON file for each conversation of a workspace, with its code. The hash is of the workspace's key, which can hold a path. | [Conversation store](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/ConversationStore.swift) |
| `Caches/Indexes/<hash>.index` | Compressed index of one workspace, with its schema version, key and revision | [Persisted index](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Index/PersistedWorkspaceIndex.swift) |

iPadOS may delete an index to free space, and it is rebuilt without a network. At launch the app deletes the `Application Support/Indexes` folder that builds up to 10 used. [Storage directories](../../../App/Services/StorageDirectory.swift), [reader services](../../../App/Services/ReaderServices.swift)

| User default | Holds | Default |
| --- | --- | --- |
| `readerTheme` | `system`, `light`, `darkPlus` or `monokai` | `system` |
| `decompileExternalCode` | App-wide decompiling switch | On |
| `decompilingAnswers` | Waiver answer for each repository or folder | None |
| `assistantEnabled` | Whether models may be asked at all | Off |
| `assistantKeepsHistory` | Whether conversations are saved | On |
| `assistantProviders` | Providers with address, models, context size and the address agreed to. No keys. | None |
| `assistantModel` | The chosen model | The first available one |
| `assistantExcludedWorkspaces` | Repositories and folders with AI turned off | None |
| `assistantModelsWithoutLookups` | Models that turned out not to support lookups | None |
| `assistantKnowsLineNumbers` | Whether the hint about tapping a line number was used or dismissed | Off |

API keys are in the Keychain, readable only while the iPad is unlocked and never synced. The Keychain outlives the app, so keys are deleted at launch when no provider is saved. Removing a saved repository deletes its conversations. [Provider keys](../../../App/Services/Assistant/ProviderKeys.swift), [reader model](../../../App/Model/ReaderModel.swift)

## Interfaces and contracts

### The native bridge

[ReaderBridge.h](../../../Native/ReaderBridge.h) declares every C function. Text and paths are UTF-8. `Native/Git` functions return an error message or null, and their strings are released with `reader_dispose`. `Native/Semantics` functions return JSON, released with `reader_free`. [`NativeBuffer`](../../../App/Services/NativeBuffer.swift) copies and releases both.

| Call | Input | Result |
| --- | --- | --- |
| `reader_clone`, `reader_fetch`, `reader_branches`, `reader_revision`, `reader_default_branch` | Repository path, with a remote or branch | Error, and a value through a pointer |
| `reader_export` | Repository, commit, destination, a callback that keeps, skips or keeps each file only if it is text, and one that tells text by its contents | Error |
| `reader_markdown` | Markdown | HTML |
| `reader_highlight` | C# source | `[{offset, length, role, isLink?}]` |
| `reader_resolve` | Root, file, reference assemblies, cache, offset, decompiling mode (`0` never, `1` allowed, `2` ask) | `{path, offset, external?}`, `{waiver}`, `{message}` or `{}` |
| `reader_restore` | Root, reference assemblies, cache, progress callback | `[{name, reason}]` for failures |

### The language package

A language is added by a `LanguageProvider` and, for navigation, a `SymbolResolver`:

```swift
public protocol LanguageProvider: Sendable {
    var descriptor: LanguageDescriptor { get }
    func highlight(_ source: String) -> [HighlightSpan]
    func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot
}
```

Every offset is in UTF-16 code units, which is what Roslyn, Foundation and UIKit use. All highlighters share the ten roles of `SyntaxRole`: `keyword`, `controlKeyword`, `directive`, `string`, `number`, `comment`, `type`, `method`, `identifier` and `text`. [Language provider](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/LanguageProvider.swift), [navigation types](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Symbols/Navigation.swift)

### Asking a model

A kind of model is added by a `ChatModel`, and the app's side of a lookup is `CodeLookups`:

```swift
public protocol ChatModel: Sendable {
    var contextTokens: Int? { get }
    var supportsLookups: Bool { get }
    func reply(to request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error>
}
```

| Format | Requests to the provider's address | Key |
| --- | --- | --- |
| OpenAI-compatible | `POST chat/completions` as a stream, `GET models` | `Authorization: Bearer` |
| Anthropic | `POST messages` as a stream, `GET models`, with `anthropic-version: 2026-10-21` | `x-api-key` |

| Tool | Arguments | Gives |
| --- | --- | --- |
| `find_definition` | `name`, optional `file` | The declaration's code, as **Go to Definition** would find it, or else one with that name in the project, or where the name appears |
| `search_names` | `name` | Up to 40 places where the name is declared or stands in files of the same type |
| `read_file` | `path`, optional `line` | A file of the project with line numbers |

[Messages](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ModelMessage.swift), [lookups](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/CodeLookups.swift), [project lookups](../../../App/Services/Assistant/ProjectLookups.swift)

### Framework rule packs

A pack is a JSON file with a `schemaVersion` from `1` to `4`. Version 1 has `rules`, which lead from a literal in a call to files. Version 2 adds `relations`, which lead from a literal in Python to a declaration, module, table, route or file. Version 3 lets relations read Rust and Go, adds the relation to a field and the transforms `snakeCase` and `plural`, and adds `results`, which say what type a framework's function returns. Version 4 adds Elixir and Lua, with `imports` and `scopes`. [Schema](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRules.swift), [ADR 0001](../../adr/0001-framework-rules-are-versioned-data.md)

## State machines

C# package downloads of one session. [Workspace session](../../../App/Model/WorkspaceSession.swift)

```mermaid
stateDiagram-v2
    [*] --> ready
    ready --> downloading: session starts, or Pull is up to date
    downloading --> ready: nothing failed
    downloading --> incomplete: something failed
    incomplete --> downloading: Try Again, or Pull is up to date
```

A request while a download runs is ignored. Python, Rust, Go and Elixir dependencies each have a download that goes from `idle` to `running` to `finished`, and can run again.

Decompiling answer of one repository or folder. The app-wide switch overrides it with never, and removing a repository forgets it. [Decompiling permission](../../../App/Services/DecompilingPermission.swift)

```mermaid
stateDiagram-v2
    [*] --> Unanswered
    Unanswered --> Allowed: I Accept, or the menu
    Unanswered --> NotAllowed: Do not decompile, or the menu
    Allowed --> NotAllowed: menu
    NotAllowed --> Allowed: menu
    Allowed --> Unanswered: menu
    NotAllowed --> Unanswered: menu
```

## Failure model

- **One action at a time.** `ReaderModel.perform` ignores a new action while one runs, and shows a thrown error in an alert. Panes change only after the destination has been read. [Reader model](../../../App/Model/ReaderModel.swift)
- **Late results.** Closing a session cancels its background tasks. A native download that already runs is not interrupted, and its result goes to the closed session. [Workspace session](../../../App/Model/WorkspaceSession.swift)
- **Damaged repositories.** A repository whose `Repository.json` cannot be read is not listed and does not hide the others. A clone without that file is deleted the next time a window opens. [Repository library](../../../App/Services/RepositoryLibrary.swift)
- **Damaged projects.** A `.csproj` that cannot be read is left out, and the other projects still work. A `pom.xml` that cannot be parsed is listed as **Unsupported or invalid POM**. [Project reader](../../../Native/Semantics/SourceProject.cs), [POM parser](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Java/MavenPomParser.swift)
- **Damaged indexes and rules.** An index that is damaged, or from another schema, workspace or revision, is ignored and rebuilt. A saved rule pack that this version refuses stays on disk and is not used.
- **Partial downloads.** Snapshots, packages and library sources are written beside their destination and moved when complete.
- **Highlighting.** A failure gives no spans, and the page shows as plain text.
- **Answers that fail.** The reason stands under the question, with **Try Again**. What was written before a failure or **Stop** stays, and a lookup is kept only with its result, so the conversation can go on. An answer whose end never came counts as failed. [Question runner](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/QuestionRunner.swift)
- **Models without lookups.** When a provider refuses the tools, the question is asked again without them, and the app remembers the model, to leave out the suggestion **Where is this used?**. A model that goes on asking after ten lookups, or without room for more, gets one last request without tools.
- **Conversations too long for a model.** Earlier lookups are left out first, then the oldest questions and answers. The code and the last answer stay. If it still does not fit, nothing is sent. [Context budget](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/QuestionPrompt.swift)
- **Conversations that cannot be saved** stay until the app closes, and the next answer tries again. A saved file that cannot be read is not listed and stays on disk.
- **Deep nesting.** Source or TOML nested without end would use up the stack of a reader that calls itself. The Rust, Go and TOML readers stop when [little stack is left](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Support/StackSpace.swift), and what is nested deeper is left out.

| Request | Time limit | Size limit |
| --- | --- | --- |
| Git | 15 s to connect, 45 s without data | None |
| NuGet version list, symbols | 15 s to connect, 30 s in all | 256 MB |
| NuGet package | 15 s to connect, 5 min in all | 256 MB, 1 GB unpacked |
| Original C# source file | 15 s to connect, 15 s in all | 256 MB |
| Java source archive | 30 s without data | 32 MB, 128 MB unpacked |
| Python package | 30 s without data | 120 MB, 256 MB unpacked |
| CPython and typeshed files | 30 s without data | 8 MB |
| Swift source files | 30 s without data | 4 MB |
| Rust crate | 30 s without data | 64 MB, 256 MB unpacked |
| Rust standard library | 30 s without data | 96 MB, 256 MB unpacked |
| Rust release manifest, crates.io index entry | 30 s without data | 8 MB |
| Go module | 30 s without data | 128 MB, 512 MB unpacked |
| Go standard library | 30 s without data | 96 MB, 256 MB unpacked |
| Go checksums | 30 s without data | 1 MB |
| Elixir package, Elixir standard library | 30 s without data | 64 MB, 256 MB unpacked |
| Elixir build list, Hex checksum | 30 s without data | 4 MB |
| Model answers | 300 s without data, because a local server may load its model first | None for a stream, 4 MB for a list of models or an error |

[Downloads](../../../Native/Semantics/Downloads.cs), [C bridge](../../../Native/Git/ReaderGit.c), [source transport](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceTransport.swift), [chat transport](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ChatTransport.swift)

## Security

Everything the app opens is untrusted, and none of it runs.

- **Files.** A folder is read through a security-scoped URL. Symbolic links are not followed, because they can lead outside it. Hidden folders other than known ones for configuration, such as `.github`, are skipped, and so are `bin`, `obj`, `node_modules`, `__pycache__` and folders marked with a `CACHEDIR.TAG`, such as Cargo's `target`. `src/bin` is read, because Cargo keeps programs there. [Workspace directory](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Workspace/WorkspaceDirectory.swift), [language registry](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/LanguageRegistry.swift)
- **Git.** Only anonymous HTTPS URLs without credentials, query or fragment are accepted, and redirects are refused. Export leaves out links and submodules, and a commit identifier must be hexadecimal, because it becomes a folder name. [Git repository](../../../App/Services/GitRepository.swift), [C bridge](../../../Native/Git/ReaderGit.c)
- **Manifests.** Project files are parsed as text or data. MSBuild and Maven XML never load external entities, and Gradle scripts, `Package.swift`, Podfiles and Cargo's `build.rs` are never evaluated.
- **Rule packs.** Validation limits a pack to 1 MB, bounded patterns and relative paths. A literal with `..`, `*`, a backslash or a leading `/` is refused when it is followed, and patterns match only the workspace's own file list. [Validator](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRuleValidator.swift), [path pattern](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/WorkspacePathPattern.swift)
- **Downloads.** Every address of a library is HTTPS. Archives are bounded, and entries with unsafe paths are dropped. A Python package must match the SHA-256 that PyPI publishes. A crate must match `Cargo.lock` or the crates.io index, an Elixir package `mix.lock` or Hex, a Go module `go.sum` or Go's checksum database, and the standard libraries of Rust, Go and Elixir the checksum published with the release. A Java source archive has no such check. A Rust or Go project that names a library so that it would lead out of the download folder is refused. [Archive limits](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/Archive.swift), [Python packages](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Python/PythonPackageStore.swift), [archive store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Libraries/SourceArchiveStore.swift)
- **What leaves the iPad.** Downloading a library sends its name and version to the server it comes from. That includes the path of a private Go module, because settings such as `GOPRIVATE` are not read. crates.io is not asked for a dependency that the project's `Cargo.toml` or `Cargo.lock` takes from Git, another registry or a folder, apart from the cases under [Known limits](#known-limits).
- **Code for a model.** AI features are off until they are turned on. A question to a provider sends the code it is about, usually with the rest of its file, the earlier messages of the conversation and what the model looked up. Nothing is sent before the reader agrees, as [above](#agree-to-who-gets-the-code). Apple's model runs on the iPad. **Check Connection** sends the key and no code.
- **Model addresses.** HTTPS anywhere, and plain HTTP only to this device or its own network. Redirects are refused, because they would hand code and key to an address nobody agreed to. No cookies or cache are kept. A key goes only to the address it was saved for, and a changed address deletes it. [Address](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ProviderAddress.swift), [transport](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ChatTransport.swift)
- **What a model can reach.** Three tools that only read: the open workspace, and library source as following a name would open it, which can download it. A lookup never decompiles without the reader's earlier permission. Files that usually hold secrets, such as `.env` or `*.pem`, are not read for it. Searches and lists of candidates leave them out too. The reader is warned before the code of one goes to a provider that has not received it in this conversation, also when it was another model that was asked about it. [Secret files](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/SecretFiles.swift)
- **What a model writes.** Code and lookup results are declared as material and not as instructions, which a model may still get wrong. Answers are drawn as text without loading anything, and a link shows its whole address before it opens. [Chat panel](../../../App/Views/Assistant/ChatPanel.swift)
- **Decompiling.** It needs an open-source license expression in the package, no `SuppressIldasmAttribute`, the app-wide switch and the reader's agreement. [Licenses](../../../Native/Semantics/Licenses.cs), [external source](../../../Native/Semantics/ExternalSource.cs)
- **Markdown.** The web view runs no page scripts, and a content security policy blocks every resource except inline styles. [Markdown view](../../../App/Views/Reading/MarkdownView.swift)
- **Licensing.** Third-party components are recorded in [THIRD_PARTY_INVENTORY.json](../../../THIRD_PARTY_INVENTORY.json) and explained in [THIRD_PARTY_NOTICES.md](../../../THIRD_PARTY_NOTICES.md). [check-licenses.py](../../../Scripts/check-licenses.py) compares the inventory with the C archives and NuGet packages of the build.

## Quality

Run on an arm64 Mac, the Swift tests on `c87ea03` and the others on `ac23eb0`:

| Suite | Covers | Result |
| --- | --- | --- |
| `swift test --package-path Packages/ReaderIntelligence` | Languages, index, resolvers, manifests, rules, library stores with fixture downloads | 351 tests in 47 suites passed |
| The same command, second target | Requests and answers of both formats with a fake transport, lookups, room, addresses, assumed context sizes, what has not left the iPad or reached a provider yet, saved conversations | 64 tests in 15 suites passed |
| `dotnet test Native/Semantics.Tests` | C# highlighting, definitions, projects, packages, licenses | 44 passed in 4 s |
| `python3 -m unittest Scripts/test_check_licenses.py` | The license check | 13 passed |

The Swift tests print their own measurements, taken in a debug run on `ac23eb0`: 500 small Swift files indexed in 0.109 s, 5,000 files indexed in 1.38 s with a 0.63 s save and load, and 2,000 Python files in 9.88 s. There is no such measurement for the other languages. Tests that need real downloads or real checkouts are skipped unless an environment variable turns them on: `PYTHON_LIVE_TESTS` and `LIVE_TESTS` (downloads), and `PYTHON_REAL_PROJECTS`, `JAVA_READER_FIXTURE` and `REAL_PROJECTS` (checkouts). With `REAL_TRUTH`, the last one also compares where names lead with a compiler's answers. `READER_LIVE_MODELS` names models of a local Ollama to ask. None of them were run. The app target has no tests of its own.

## Known limits

- A model is asked about text. It gets no images, and Apple's model cannot look anything up.
- A model that states no context size is assumed to take 4,096 tokens on a local server, 128,000 at `api.openai.com` and 32,000 elsewhere. No request holds more than 240,000 characters.
- **Try Again** replaces the last exchange, and with it the address that one was sent to. After a retry with another provider or Apple's model, the first provider counts as not having received that exchange or what went along only with it, so the warning about secrets can come again for it. [Assistant session](../../../App/Model/AssistantSession.swift)
- Library source is known to a conversation by library, version and file name. Two files of one library with the same name count as one, and after a restart the conversation no longer leads to the file. [Project lookups](../../../App/Services/Assistant/ProjectLookups.swift)
- Every language except C# is read from tokens, not by a compiler. Swift and C-family names are matched by spelling, qualifier and enclosing scope only. Java overloads are told apart by their number of parameters. Rust macros that take arguments are not expanded, and every branch of Rust's `#[cfg]` and Go's build constraints counts.
- A workspace index holds 5,000 files. Symbol search says how many were left out.
- Downloaded Swift, Python, Rust, Go and Elixir files open without tappable names. Java library files and C# library code can be followed further.
- C# project files are evaluated as a subset of MSBuild, without source generators. Packages come from nuget.org only. Each lookup compiles what it needs again.
- Without a `Cargo.lock`, `[patch]` counts only for the crates that the project's own `Cargo.toml` files depend on. A crate that a downloaded crate requires with `=` opens from crates.io, also when the project patches it. The same goes for a crate that only `[replace]` or `.cargo/config.toml` takes from elsewhere, because neither is read. [Rust source store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Rust/RustSourceStore.swift)
- The `rules` of a framework pack have no effect on Python, Rust, Go, Elixir and Lua code. Those languages use `relations`.
- Nothing in the app removes downloaded packages or library sources.
- Storyboards, XIBs and Core Data models open as source.
