# Glossary
covers: product and technical terms used by Code Reader and its build

## Terms

| Term | Meaning | Where it appears |
| --- | --- | --- |
| Ambiguous navigation | Navigation result (`NavigationOutcome.ambiguous`) returned when multiple declarations or rule targets match a tap; opens the **Choose Destination** sheet instead of guessing. | [Swift & Apple reader](../features/swift-and-apple-reader.md) |
| App appearance | Whether the app draws light or dark. | [Reader themes](../features/reader-themes.md) |
| Application Support | System directory where the app stores its downloaded repositories and packages. | [Architecture data](../architecture/README.md#data) |
| Bare repository | Git object and reference storage without a checked-out working tree. | [Repository course](../course/02-read-a-saved-repository.md) |
| Branch | A named Git ref pointing to a commit. The library keeps a selected branch and previously opened revisions. | [Git library](../features/git-library.md) |
| C ABI | Native calling convention used by Swift to call C functions or AOT exports and pass pointers across the language boundary. | [Architecture interfaces](../architecture/README.md#interfaces-and-contracts) |
| Call hierarchy | Incoming callers and outgoing callees computed from indexed workspace references inside `WorkspaceIndex`. | [Swift & Apple reader](../features/swift-and-apple-reader.md) |
| Capability | Independently selectable `LanguageCapabilities` flag (such as `.syntaxHighlighting`, `.fileOutline`, or `.resourcePreview`) declared on a `LanguageDescriptor`. | [Architecture components](../architecture/README.md#components) |
| Central package management | Package versions kept for several projects in `Directory.Packages.props`. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| cmark-gfm | Native library that parses Markdown and supports GitHub Flavored Markdown extensions. | [Markdown course](../course/04-read-markdown.md) |
| Code theme | Set of colors for the C# page: background, line numbers, text and syntax roles. | [Reader themes](../features/reader-themes.md) |
| Commit | Git object identifying a fixed tree and its history. The app displays an abbreviated commit ID. | [Git library](../features/git-library.md) |
| Compilation reference | A Roslyn reference built from another in-memory source project compilation. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Content security policy | WebKit page policy that permits inline styles and blocks document subresources in Rendered mode. | [Markdown course](../course/04-read-markdown.md) |
| Continuation | Swift value that resumes a waiting `async` function once a callback has a result. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Control keyword | A keyword that steers execution, such as `if` or `return`, colored apart from other keywords in some themes. | [Theme course](../course/05-choose-a-reader-theme.md) |
| Decompiling | Rebuilding C# from a compiled library. | [Library code](../features/library-code.md) |
| Declarative rule pack | Versioned, data-only JSON `FrameworkRulePack` mapping literal source calls to relative workspace paths with no executable code. | [Framework rules](../features/framework-rules.md) |
| Decompiling waiver | The alert that asks the reader to confirm permission before decompiled code is shown. | [Library code](../features/library-code.md) |
| Definition | Declaration of a symbol bound by Roslyn. A jump opens it in the workspace or as library code. | [C# reader](../features/csharp-reader.md) |
| Derived data | Xcode build outputs and intermediate files. The documented simulator and device commands set distinct directories under `.build/`. | [Deployment](../deploy/README.md#deploying-and-rolling-back) |
| Documentation ID | Roslyn's string name for a symbol, used to find the same member in another compilation. | [Library code course](../course/08-read-library-code.md) |
| Downloaded | Library section listing public Git repositories already saved on the iPad. | [Git library](../features/git-library.md) |
| dSYM | Apple's debugging symbol bundle. An archive receives one for `ReaderSemantics.framework`. | [Deployment](../deploy/README.md#environments) |
| Files picker | iPad system UI for granting access to a selected folder. | [Files folders](../features/files-folders.md) |
| File outline | Nested declaration tree built from a file's indexed symbols, opened from the **Outline** toolbar button. | [Swift & Apple reader](../features/swift-and-apple-reader.md) |
| Force-push | Remote branch update that can replace its tip with a commit outside the previous branch history. | [Repository course](../course/02-read-a-saved-repository.md) |
| Fragment | The part of a link after `#`. In a Markdown link, it can name a heading anchor. | [Markdown course](../course/04-read-markdown.md) |
| Framework call site | Recorded call expression (such as `Image("Logo")`) carrying its literal string argument when uninterpolated. | [Resources & rules course](../course/10-preview-apple-resources-and-rules.md) |
| GitHub Flavored Markdown | Markdown with extensions such as tables, task lists, autolinks and strikethrough. | [Markdown reader](../features/markdown-reader.md) |
| Heading anchor | An ID added to a rendered Markdown heading for navigation within a document. | [Markdown course](../course/04-read-markdown.md) |
| Highlight span | Source range described by a UTF-16 offset, length, syntax role (`kind`) and optional link mark. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Implementation assembly | A DLL that holds method bodies, as opposed to a reference assembly. | [Library code course](../course/08-read-library-code.md) |
| Language descriptor | Declarative metadata (`LanguageDescriptor`) identifying a file format, its extensions/names, SF Symbol icon, and capabilities. | [Architecture components](../architecture/README.md#components) |
| Language registry | Central `LanguageRegistry.builtIn` lookup shared by Files enumeration and workspace file classification. | [Folder course](../course/01-open-a-files-folder.md) |
| libgit2 | C library used for Git clone, fetch, ref lookup and commit-tree export. | [Architecture components](../architecture/README.md#components) |
| Library code | Code from .NET, ASP.NET Core, a package or a DLL, with no source file in the workspace. | [Library code](../features/library-code.md) |
| License expression | The license names a package declares in its manifest, joined with words such as `OR`. | [Library code course](../course/08-read-library-code.md) |
| Main pane | The reading pane that remains when Split View closes. | [Split View](../features/split-view.md) |
| Manifest | `Repository.json`, which stores a repository's identity, remote, active branch, revision and cached branch-to-revision mappings. | [Architecture data](../architecture/README.md#data) |
| Metadata reference | A Roslyn compiler input that supplies type and member metadata, such as a bundled framework or workspace DLL. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Monokai | Dark color scheme associated with Sublime Text, offered as a code theme. | [Reader themes](../features/reader-themes.md) |
| MSBuild | The .NET project build system whose XML format the reader partially evaluates as data. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Native AOT | Ahead-of-time compilation of .NET code into native code. The AOT library is packaged as `ReaderSemantics.framework`. | [Deployment](../deploy/README.md#pipeline) |
| NuGet | The .NET package system. nuget.org is its public feed and the only one the app asks. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Package | A versioned zip file of assemblies and a manifest that .NET projects depend on. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Package bundle | Apple directory treated as a package by iPadOS (such as `.xcodeproj`, `.xcassets`, `.xcdatamodeld`, or `.lproj`) that `LanguageRegistry` allows the reader to descend into. | [Folder course](../course/01-open-a-files-folder.md) |
| Package cache | The `Packages/` folder in Application Support holding packages, symbols, fetched source and shown library files. | [Architecture data](../architecture/README.md#data) |
| PBXProj | Xcode project file (`project.pbxproj`) parsed as pure data for targets, dependencies, package products, and build configurations. | [Swift & Apple course](../course/09-navigate-swift-and-apple-code.md) |
| PDB | A file of debugging symbols that links compiled code to source files. | [Library code course](../course/08-read-library-code.md) |
| Privacy manifest | The file that declares which required-reason Apple APIs the app uses and why. | [Deployment](../deploy/README.md#topology) |
| Project reference | A project XML entry pointing to another source project used during compilation. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Pull | The app operation that fetches from the remote and saves the remote tip for the current branch. | [Git library](../features/git-library.md) |
| Reading position | The in-memory Markdown mode and scroll anchors associated with an open pane or saved second-pane location. | [Architecture data](../architecture/README.md#data) |
| Ref | A Git name pointing to an object. A remote-tracking ref under `refs/remotes/origin/` records a locally fetched branch tip. | [Repository course](../course/02-read-a-saved-repository.md) |
| Reference assembly | A DLL that supplies compiler-visible API metadata without method bodies. .NET 10 and ASP.NET Core 10 reference assemblies are bundled with the app. | [Architecture components](../architecture/README.md#components) |
| Refresh Branches | Fetch action that updates available branch refs and the branch list. | [Git library](../features/git-library.md) |
| Refspec | Git mapping from upstream branch refs to local tracking refs. The app's fetch mapping permits forced updates. | [Repository course](../course/02-read-a-saved-repository.md) |
| Rendered | Markdown view that displays formatted HTML. | [Markdown reader](../features/markdown-reader.md) |
| Resource preview | Read-only structured inspector for asset catalogs, string catalogs, `.strings`, `.plist`, `.entitlements`, and `.xcprivacy` files. | [Resource previews](../features/resource-previews.md) |
| Roslyn | .NET compiler APIs used to tokenize C#, build in-memory compilations and bind symbol references. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Runtime pack | The package holding the compiled code behind .NET or ASP.NET Core. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Scheme | Xcode's named configuration for selecting a build target and build or run action. | [Deployment](../deploy/README.md#environments) |
| Second pane | The reading pane that receives file selections and internal link destinations in Split View. | [Split View](../features/split-view.md) |
| Security-scoped URL | URL from Files that the app can use to gain scoped access to a directory outside its own container. | [Folder course](../course/01-open-a-files-folder.md) |
| Semantic model | Roslyn view of a syntax tree in its compilation, used to bind source expressions to symbols. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Signatures | A type's declarations written without method bodies. | [Library code](../features/library-code.md) |
| Snapshot | On-device export of supported reading and analysis files from a particular Git commit. | [Architecture data](../architecture/README.md#data) |
| Source | Markdown view that displays the original text and allows selection. | [Markdown reader](../features/markdown-reader.md) |
| Source Link | A map stored in a PDB from build-time file paths to the URLs of the source files. | [Library code course](../course/08-read-library-code.md) |
| Split View | The app's two-pane reading mode inside one workspace. | [Split View](../features/split-view.md) |
| String Catalog | Apple's JSON localization format (`.xcstrings`), searchable in Preview mode. | [Resource previews](../features/resource-previews.md) |
| SuppressIldasmAttribute | An attribute an author puts on an assembly so that tools do not take it apart. The app honors it. | [Library code course](../course/08-read-library-code.md) |
| SwiftPM | Swift Package Manager, whose `Package.swift` manifests and `Package.resolved` lockfiles are parsed as pure data. | [Swift & Apple course](../course/09-navigate-swift-and-apple-code.md) |
| SwiftUI | Apple's declarative UI framework used for pane layout, sidebar navigation and reading controls. | [Architecture components](../architecture/README.md#components) |
| Symbol server | A web server that returns the PDB belonging to a DLL. | [Library code course](../course/08-read-library-code.md) |
| Syntax role | What the highlighter says a range is, such as a type, method or string. The theme turns it into a color. | [Theme course](../course/05-choose-a-reader-theme.md) |
| Syntax trivia | Roslyn's term for source text such as comments and preprocessor directives that hangs off tokens. | [Theme course](../course/05-choose-a-reader-theme.md) |
| Target framework | Identifier, such as `net10.0`, that names a project's intended API platform. Lookup chooses one target when evaluating project settings. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Third-party inventory | Machine-readable component list in `THIRD_PARTY_INVENTORY.json`, validated against manifests by `Scripts/check-licenses.py`. | [Deployment](../deploy/README.md#environments) |
| Transitive dependency | A project or package needed because something you reference depends on it. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Type hierarchy | Supertypes/conformances and subtypes/conformers computed across indexed workspace declarations in `WorkspaceIndex`. | [Swift & Apple reader](../features/swift-and-apple-reader.md) |
| UIKit | Apple's UI framework used here for selectable C# and Markdown source text. | [Architecture components](../architecture/README.md#components) |
| User defaults | Apple's per-app key-value storage for preferences. It holds the theme and decompiling choices. | [Architecture data](../architecture/README.md#data) |
| UTF-16 offset | Position measured in UTF-16 code units. Roslyn offsets match Foundation text ranges. | [Architecture interfaces](../architecture/README.md#interfaces-and-contracts) |
| WebKit | Apple's web content framework used here to display cmark-gfm HTML. | [Markdown course](../course/04-read-markdown.md) |
| WebKit content world | A JavaScript execution environment. The app's reading-position script uses `defaultClient`, separate from document scripts. | [Split View course](../course/06-read-in-split-view.md) |
| Workspace | The active Files folder or repository revision, together with its indexed reading paths. | [Architecture components](../architecture/README.md#components) |
| Workspace index | The bounded LRU `WorkspaceIndex` actor holding per-file symbol snapshots and inverted lookup maps for non-C# languages. | [Swift & Apple course](../course/09-navigate-swift-and-apple-code.md) |
| XCAssets | Apple asset catalog bundle (`.xcassets`) containing `Contents.json` metadata and color/image resources. | [Resource previews](../features/resource-previews.md) |
| XCConfig | Xcode build configuration file (`.xcconfig`) with `#include` directives and `KEY = VALUE` settings. | [Swift & Apple course](../course/09-navigate-swift-and-apple-code.md) |
