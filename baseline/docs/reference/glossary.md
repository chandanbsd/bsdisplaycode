# Glossary
covers: the product and technical terms these documents use

## Terms

| Term | Meaning | Where it appears |
| --- | --- | --- |
| Actor | A Swift type whose methods run one at a time, off the main thread. | [Folder course](../course/01-open-a-files-folder.md) |
| Added place | Code from another line or file that joined a conversation, so that a question can be about both. | [Ask a model](../features/ask-a-model.md) |
| ADR | Architecture decision record: one decision and its reason, in `baseline/adr/`. | [Architecture](../architecture/README.md#what-the-system-is) |
| API key | The secret with which a provider knows whose account a question belongs to. The app keeps it in the Keychain. | [Ask a model](../features/ask-a-model.md) |
| App appearance | Whether the app draws light or dark. | [Reader themes](../features/reader-themes.md) |
| App Transport Security | The iPadOS rule that blocks connections without HTTPS. The app has an exception for the local network. | [Deployment](../deploy/README.md#configuration-and-secrets) |
| Apple On-Device | Apple's language model, which runs on the iPad itself. It needs iPadOS 26 and Apple Intelligence. | [Ask a model](../features/ask-a-model.md) |
| Application Support | System folder where the app keeps repositories, packages, library sources, rule packs and conversations. | [Architecture data](../architecture/README.md#data) |
| Arity | The number of parameters of a method or arguments of a call. It tells Java overloads apart. | [Java course](../course/11-navigate-a-java-project.md) |
| Bare repository | Git object and reference storage without a checked-out working tree. | [Repository course](../course/02-read-a-saved-repository.md) |
| Branch | A named Git ref pointing to a commit. The library keeps a selected branch and previously opened revisions. | [Git library](../features/git-library.md) |
| Build constraint | A line or file name that limits a Go file to a platform. The app reads the files for every platform. | [Go course](../course/14-navigate-a-go-project.md) |
| C ABI | Native calling convention used by Swift to call C functions or AOT exports and pass pointers across the language boundary. | [Architecture interfaces](../architecture/README.md#interfaces-and-contracts) |
| C3 order | The order in which Python searches the base classes of a class. | [Python course](../course/12-navigate-a-python-project.md) |
| Call hierarchy | The callers of a function and the calls it makes, as far as the index can establish them. | [Swift and Apple reader](../features/swift-and-apple-reader.md) |
| Candidates | Declarations or files that fit a name equally well, listed in **Choose Destination**. | [Swift and Apple reader](../features/swift-and-apple-reader.md) |
| Cargo | Rust's build tool. The app reads its `Cargo.toml` and `Cargo.lock` as data. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Central package management | Package versions kept for several projects in `Directory.Packages.props`. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| cgo | Go's way to call C code. Names that come from it have no Go source. | [Go course](../course/14-navigate-a-go-project.md) |
| cmark-gfm | Native library that parses Markdown and supports GitHub Flavored Markdown extensions. | [Markdown course](../course/04-read-markdown.md) |
| Code anchor | The lines a conversation is about, kept with their text so that they can be found after an edit. | [Asking course](../course/15-ask-a-model-about-code.md) |
| Code theme | Colors of a code page: background, line numbers and one for each syntax role. | [Reader themes](../features/reader-themes.md) |
| Commit | Git object identifying a fixed tree and its history. The app displays an abbreviated commit ID. | [Git library](../features/git-library.md) |
| Compilation reference | A Roslyn reference built from another in-memory source project compilation. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Content security policy | WebKit page policy that permits inline styles and blocks document subresources in Rendered mode. | [Markdown course](../course/04-read-markdown.md) |
| Context size | How much a model can take in for one answer, counted in tokens. | [Asking course](../course/15-ask-a-model-about-code.md) |
| Continuation | Swift value that resumes a waiting `async` function once a callback has a result. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Control keyword | A keyword that steers execution, such as `if` or `return`, colored apart from other keywords in some themes. | [Theme course](../course/05-choose-a-reader-theme.md) |
| Crate | One library or program that Cargo builds, and what crates.io publishes. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Decompiling | Rebuilding C# from a compiled library. | [Library code](../features/library-code.md) |
| Decompiling waiver | The alert that asks the reader to confirm permission before decompiled code is shown. | [Library code](../features/library-code.md) |
| Definition | The declaration that a name refers to, in the workspace or in library source. | [C# reader](../features/csharp-reader.md) |
| Derived data | Xcode build outputs and intermediate files. The documented simulator and device commands set distinct directories under `.build/`. | [Deployment](../deploy/README.md#deploying-and-rolling-back) |
| Documentation ID | Roslyn's string name for a symbol, used to find the same member in another compilation. | [Library code course](../course/08-read-library-code.md) |
| Downloaded | Library section listing public Git repositories already saved on the iPad. | [Git library](../features/git-library.md) |
| dSYM | Apple's debugging symbol bundle. An archive receives one for `ReaderSemantics.framework`. | [Deployment](../deploy/README.md#environments) |
| Embedding | A Go struct or interface that holds another type without a field name, and so has its members. | [Go course](../course/14-navigate-a-go-project.md) |
| Entry point | A function that starts a program: a Java `main` method, the `main` function of a Rust or Go program, or a target named in a Python project file. | [Python reader](../features/python-reader.md) |
| Exchange | One question with what came of it: the answer, the lookups and the notes. | [Asking course](../course/15-ask-a-model-about-code.md) |
| Field tag | The string after a field of a Go struct. GORM's tags name other fields and tables. | [Go course](../course/14-navigate-a-go-project.md) |
| Files picker | iPad system UI for granting access to a selected folder. | [Files folders](../features/files-folders.md) |
| Force-push | Remote branch update that can replace its tip with a commit outside the previous branch history. | [Repository course](../course/02-read-a-saved-repository.md) |
| Fragment | The part of a link after `#`. In a Markdown link, it can name a heading anchor. | [Markdown course](../course/04-read-markdown.md) |
| Framework call site | A recorded call with its first argument, when that is a plain string. | [Resources and rules course](../course/10-preview-apple-resources-and-rules.md) |
| GitHub Flavored Markdown | Markdown with extensions such as tables, task lists, autolinks and strikethrough. | [Markdown reader](../features/markdown-reader.md) |
| Go module | A folder with a `go.mod`, versioned and published as one unit. | [Go course](../course/14-navigate-a-go-project.md) |
| GORM | A Go library that maps structs to database tables. | [Go course](../course/14-navigate-a-go-project.md) |
| Gutter | The line numbers in front of the code. They are part of the shown text and not of the source. | [Asking course](../course/15-ask-a-model-about-code.md) |
| h1 checksum | Go's checksum of a module: that of a list of its files with their own checksums. | [Go course](../course/14-navigate-a-go-project.md) |
| Heading anchor | An ID added to a rendered Markdown heading for navigation within a document. | [Markdown course](../course/04-read-markdown.md) |
| Highlight span | Offset, length, syntax role and whether the text can be tapped. | [Theme course](../course/05-choose-a-reader-theme.md) |
| impl block | Where Rust code writes the methods of a type, or how a type implements a trait. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Implementation assembly | A DLL that holds method bodies, as opposed to a reference assembly. | [Library code course](../course/08-read-library-code.md) |
| Import root | A folder from which Python imports start. | [Python course](../course/12-navigate-a-python-project.md) |
| Interface | In Go, a set of methods. A type implements it by having them. | [Go course](../course/14-navigate-a-go-project.md) |
| Keychain | The encrypted store of iPadOS for passwords and keys. | [Asking course](../course/15-ask-a-model-about-code.md) |
| Language capability | A flag on a format: outline, resource preview or Markdown rendering. | [Resources and rules course](../course/10-preview-apple-resources-and-rules.md) |
| Language model | A program that answers questions in words. The app sends it code and a question. | [Ask a model](../features/ask-a-model.md) |
| Language provider | The type that highlights and indexes one language. | [Architecture](../architecture/README.md#the-language-package-1) |
| Language registry | The one list of formats the app shows, used for Files folders and Git snapshots. | [Folder course](../course/01-open-a-files-folder.md) |
| libgit2 | C library used for Git clone, fetch, ref lookup and commit-tree export. | [Architecture components](../architecture/README.md#components) |
| Library code | Code from .NET, ASP.NET Core, a package or a DLL, with no source file in the workspace. | [Library code](../features/library-code.md) |
| License expression | The license names a package declares in its manifest, joined with words such as `OR`. | [Library code course](../course/08-read-library-code.md) |
| Lock file | A file such as `uv.lock`, `Cargo.lock` or `gradle.lockfile` that fixes the exact versions of dependencies. | [Python course](../course/12-navigate-a-python-project.md) |
| Lookup | A model's request to see more code: a definition, the places of a name, or a file. The API formats call it a tool call. | [Asking course](../course/15-ask-a-model-about-code.md) |
| Main pane | The reading pane that remains when Split View closes. | [Split View](../features/split-view.md) |
| Manifest | A file that describes a project, such as `pom.xml` or `pyproject.toml`. For a saved repository, `Repository.json`. | [Architecture data](../architecture/README.md#data) |
| Maven Central | The public repository from which Java source archives are downloaded. | [Java course](../course/11-navigate-a-java-project.md) |
| Metadata reference | A Roslyn compiler input that supplies type and member metadata, such as a bundled framework or workspace DLL. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Module graph | The crates of a workspace and the modules that `mod` items connect in each. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Monokai | Dark color scheme associated with Sublime Text, offered as a code theme. | [Reader themes](../features/reader-themes.md) |
| MSBuild | The .NET project build system whose XML format the reader partially evaluates as data. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Native AOT | Ahead-of-time compilation of .NET code into native code. The AOT library is packaged as `ReaderSemantics.framework`. | [Deployment](../deploy/README.md#pipeline) |
| NuGet | The .NET package system. nuget.org is its public feed and the only one the app asks. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Ollama | A program that runs language models on a computer of your own. | [Ask a model](../features/ask-a-model.md) |
| Outline | The declarations of one file, nested as they are written. | [Swift and Apple reader](../features/swift-and-apple-reader.md) |
| Package | A versioned zip file of assemblies and a manifest that .NET projects depend on. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Package bundle | A folder that iPadOS treats as one document, such as `.xcodeproj`. The registry lists the ones the app looks into. | [Folder course](../course/01-open-a-files-folder.md) |
| Package cache | The `Packages/` folder with NuGet packages, symbols, fetched source and shown library files. | [Architecture data](../architecture/README.md#data) |
| Pane history | One reading pane and the places it can go back to. | [Split View course](../course/06-read-in-split-view.md) |
| PDB | A file of debugging symbols that links compiled code to source files. | [Library code course](../course/08-read-library-code.md) |
| Pin | The one exact version a project fixes for a dependency. In Go, every requirement is one. | [Python course](../course/12-navigate-a-python-project.md) |
| Prelude | The names that Rust makes available in every file, such as `Option` and `Vec`. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Privacy manifest | The file that declares which required-reason Apple APIs the app uses and why. | [Deployment](../deploy/README.md#topology) |
| Project overview | What the manifests and sources of a workspace say about its projects, shown in the sidebar. | [Architecture](../architecture/README.md#index-a-workspace) |
| Project reference | A project XML entry pointing to another source project used during compilation. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Provider | Who answers questions about code: a company with an API or a server of your own. | [Ask a model](../features/ask-a-model.md) |
| Pull | The app operation that fetches from the remote and saves the remote tip for the current branch. | [Git library](../features/git-library.md) |
| PyPI | The public index from which pinned Python packages are downloaded. | [Python course](../course/12-navigate-a-python-project.md) |
| Reading position | Whether a pane shows source, and what is at its top. It survives going back and swapping panes. | [Split View course](../course/06-read-in-split-view.md) |
| Receiver | The value a method is called on. In Go, the parameter before the method's name. | [Go course](../course/14-navigate-a-go-project.md) |
| Ref | A Git name pointing to an object. A remote-tracking ref under `refs/remotes/origin/` records a locally fetched branch tip. | [Repository course](../course/02-read-a-saved-repository.md) |
| Reference assembly | A DLL that supplies compiler-visible API metadata without method bodies. .NET 10 and ASP.NET Core 10 reference assemblies are bundled with the app. | [Architecture components](../architecture/README.md#components) |
| Refresh Branches | Fetch action that updates available branch refs and the branch list. | [Git library](../features/git-library.md) |
| Refspec | Git mapping from upstream branch refs to local tracking refs. The app's fetch mapping permits forced updates. | [Repository course](../course/02-read-a-saved-repository.md) |
| Relation | A rule that leads from a string in a call to a declaration, field, module, table, route or file, in Python, Rust and Go. | [Python course](../course/12-navigate-a-python-project.md) |
| Relationship | What a Java annotation connects, such as an endpoint or an injection. | [Java course](../course/11-navigate-a-java-project.md) |
| Release | One exact published version of a Java library. Only a release has a source archive to download. | [Java course](../course/11-navigate-a-java-project.md) |
| Rendered | Markdown view that displays formatted HTML. | [Markdown reader](../features/markdown-reader.md) |
| Resolver | The type that decides what a name in one language refers to. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| Resource preview | Read-only structured inspector for asset catalogs, string catalogs, `.strings`, `.plist`, `.entitlements`, and `.xcprivacy` files. | [Resource previews](../features/resource-previews.md) |
| Results | The part of a rule pack that says which type a framework's function returns. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Roslyn | .NET compiler APIs used to tokenize C#, build in-memory compilations and bind symbol references. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Route | A URL that a web framework connects to a function. **Symbols** finds it by its path. | [Python reader](../features/python-reader.md) |
| Rule pack | A JSON file with framework rules. It is data and cannot run anything. | [Framework rules](../features/framework-rules.md) |
| Runtime pack | The package holding the compiled code behind .NET or ASP.NET Core. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Scheme | Xcode's named configuration for selecting a build target and build or run action. | [Deployment](../deploy/README.md#environments) |
| Second pane | The reading pane that receives file selections and internal link destinations in Split View. | [Split View](../features/split-view.md) |
| Security-scoped URL | URL from Files that the app can use to gain scoped access to a directory outside its own container. | [Folder course](../course/01-open-a-files-folder.md) |
| Semantic model | Roslyn view of a syntax tree in its compilation, used to bind source expressions to symbols. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Serde | Rust's library for converting data. Its attributes name functions and types in strings. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Server-sent events | A response that arrives line by line while the server is still working. | [Asking course](../course/15-ask-a-model-about-code.md) |
| Session | Everything known about one open workspace, its chat included. Another workspace gets a new session. | [Architecture](../architecture/README.md#components) |
| Signatures | A type's declarations written without method bodies. | [Library code](../features/library-code.md) |
| Snapshot | The readable files of one Git commit, exported to a folder. | [Architecture data](../architecture/README.md#data) |
| Source | Markdown view that displays the original text and allows selection. | [Markdown reader](../features/markdown-reader.md) |
| Source Link | A map stored in a PDB from build-time file paths to the URLs of the source files. | [Library code course](../course/08-read-library-code.md) |
| Split View | The app's two-pane reading mode inside one workspace. | [Split View](../features/split-view.md) |
| String Catalog | Apple's JSON localization format (`.xcstrings`), searchable in Preview mode. | [Resource previews](../features/resource-previews.md) |
| Stub | A Python file of declarations without code. The app takes them from typeshed. | [Python course](../course/12-navigate-a-python-project.md) |
| SuppressIldasmAttribute | An attribute an author puts on an assembly so that tools do not take it apart. The app honors it. | [Library code course](../course/08-read-library-code.md) |
| SwiftPM | Swift Package Manager, whose `Package.swift` manifests and `Package.resolved` lockfiles are parsed as pure data. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| SwiftUI | Apple's declarative UI framework used for pane layout, sidebar navigation and reading controls. | [Architecture components](../architecture/README.md#components) |
| Symbol server | A web server that returns the PDB belonging to a DLL. | [Library code course](../course/08-read-library-code.md) |
| Symbol table | The indexed files with their declarations and references by name. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| Syntax role | What the highlighter says a range is, such as a type, method or string. The theme turns it into a color. | [Theme course](../course/05-choose-a-reader-theme.md) |
| Syntax trivia | Roslyn's term for source text such as comments and preprocessor directives that hangs off tokens. | [Theme course](../course/05-choose-a-reader-theme.md) |
| Target framework | Identifier, such as `net10.0`, that names a project's intended API platform. Lookup chooses one target when evaluating project settings. | [C# course](../course/03-follow-a-csharp-definition.md) |
| Third-party inventory | The list of components with version, license and review in `THIRD_PARTY_INVENTORY.json`, read by `Scripts/check-licenses.py`. | [Deployment](../deploy/README.md#troubleshooting) |
| Token | A piece of a word, the unit in which models read, write and are billed. | [Asking course](../course/15-ask-a-model-about-code.md) |
| Toolchain | The release of Rust or Go that a project asks for. It decides which standard-library source opens. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Trait | A set of methods that Rust types can implement. **Symbol Details** shows its kind as `protocol`. | [Rust course](../course/13-navigate-a-rust-project.md) |
| Transitive dependency | A project or package needed because something you reference depends on it. | [Download course](../course/07-download-what-a-workspace-needs.md) |
| Type hierarchy | The types above and below a type, as far as the workspace declares them. | [Swift and Apple reader](../features/swift-and-apple-reader.md) |
| typeshed | The public collection of Python stubs. | [Python course](../course/12-navigate-a-python-project.md) |
| UIKit | Apple's UI framework, used here for code and Markdown source. | [Architecture](../architecture/README.md#components) |
| User defaults | Key-value storage for preferences: the theme, the decompiling choices and the settings for asking models. | [Architecture data](../architecture/README.md#data) |
| UTF-16 offset | A position in text counted in UTF-16 code units, as Roslyn, Foundation and UIKit do. | [Architecture](../architecture/README.md#interfaces-and-contracts) |
| Vendor folder | A `vendor` folder with copies of a project's dependencies. Names lead there. | [Go course](../course/14-navigate-a-go-project.md) |
| Visibility | Which modules and libraries a Java file can see, from the build files. | [Java course](../course/11-navigate-a-java-project.md) |
| WebKit | Apple's web content framework used here to display cmark-gfm HTML. | [Markdown course](../course/04-read-markdown.md) |
| WebKit content world | A JavaScript execution environment. The app's reading-position script uses `defaultClient`, separate from document scripts. | [Split View course](../course/06-read-in-split-view.md) |
| Workspace | The open Files folder or repository snapshot, with its list of files. | [Architecture](../architecture/README.md#components) |
| Workspace index | The symbols of up to 5,000 files of a workspace, saved between launches. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| XCAssets | An Apple asset catalog (`.xcassets`) with `Contents.json` files, colors and images. | [Resource previews](../features/resource-previews.md) |
| XCConfig | Xcode build configuration file (`.xcconfig`) with `#include` directives and `KEY = VALUE` settings. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
