# File map
covers: what each folder of the repository holds and which document explains it

## Folders

| Path | What it holds | Explained in |
| --- | --- | --- |
| `.agents/skills/`, `.claude/skills/` | Skills for coding agents, recorded in `skills-lock.json`. | [Baseline instructions](../../baseline.md) |
| `.github/workflows/` | The Reader workflow (tests and app build) and the baseline check. | [Deployment](../deploy/README.md#pipeline) |
| `App/` | The iPad app: its entry point and privacy manifest. | [Architecture](../architecture/README.md#the-app) |
| `App/Assets.xcassets/` | The app icon. | [Design system](../../design-system/README.md) |
| `App/Model/` | State of a window and of an open workspace, panes, files and Markdown documents. | [Folder course](../course/01-open-a-files-folder.md), [Split View course](../course/06-read-in-split-view.md) |
| `App/Services/` | Repository library, C# analysis, page reading, storage folders and decompiling permission. | [Repository course](../course/02-read-a-saved-repository.md), [C# course](../course/03-follow-a-csharp-definition.md) |
| `App/Views/` | The screen, toolbar, dialogs, status bar and themes. | [Architecture](../architecture/README.md#the-app), [theme course](../course/05-choose-a-reader-theme.md) |
| `App/Views/Reading/` | Panes with code, Markdown and resource previews. | [Split View course](../course/06-read-in-split-view.md), [Markdown course](../course/04-read-markdown.md) |
| `App/Views/Sheets/` | Clone, branches, outline, symbols, candidates, documentation and rules. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| `App/Views/Sidebar/` | Library, files, and Apple, Java and Python project sections. | [Java course](../course/11-navigate-a-java-project.md), [Python course](../course/12-navigate-a-python-project.md) |
| `assets/`, `assets/logo/` | Icon for the root README, and the source of the app icon. | [Design system](../../design-system/README.md) |
| `baseline/` | Baseline configuration and `check.py`. | [Baseline instructions](../../baseline.md) |
| `baseline/adr/` | Architecture decisions. | [Architecture](../architecture/README.md#what-the-system-is) |
| `baseline/design-system/` | How the app should look: icon, themes and colors, with a render. | [Design system](../../design-system/README.md) |
| `baseline/desired-state/` | Accepted descriptions of planned work. | [Baseline instructions](../../baseline.md) |
| `baseline/docs/` | These documents. | [Overview](../README.md) |
| `baseline/flags/` | Open points for the engineer from the last documentation run. | [Baseline instructions](../../baseline.md) |
| `baseline/interaction/` | How agents work with the engineer. | [Baseline instructions](../../baseline.md) |
| `baseline/standards/` | Coding standards. Only the template so far. | [Baseline instructions](../../baseline.md) |
| `BSDisplayCode.xcodeproj/` | App target, build phase and shared scheme. | [Deployment](../deploy/README.md#the-app-build) |
| `Native/` | The C header between Swift and native code. | [Architecture](../architecture/README.md#the-native-bridge) |
| `Native/Git/` | C bridge to libgit2 and cmark-gfm. | [Repository course](../course/02-read-a-saved-repository.md), [Markdown course](../course/04-read-markdown.md) |
| `Native/Semantics/` | C# analysis: colors, definitions, packages, library code. | [C# course](../course/03-follow-a-csharp-definition.md), [downloads](../course/07-download-what-a-workspace-needs.md), [library code](../course/08-read-library-code.md) |
| `Native/Semantics.Tests/` | Tests of the C# analysis. | [Architecture](../architecture/README.md#quality) |
| `Packages/ReaderIntelligence/` | Swift package for every language except C#. | [Architecture](../architecture/README.md#the-language-package) |
| `…/Sources/ReaderIntelligence/Apple/` | Apple project and resource parsers, and rule packs. | [Resources course](../course/10-preview-apple-resources-and-rules.md) |
| `…/Sources/ReaderIntelligence/CFamily/` | C, C++, Objective-C and Metal. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| `…/Sources/ReaderIntelligence/Frameworks/` | Rule schema, engine, validator and store. | [Resources course](../course/10-preview-apple-resources-and-rules.md) |
| `…/Sources/ReaderIntelligence/Highlighting/` | Syntax roles, spans and highlighters for configuration formats. | [Theme course](../course/05-choose-a-reader-theme.md) |
| `…/Sources/ReaderIntelligence/Index/` | Index, symbol table, resolver protocol and saved index. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| `…/Sources/ReaderIntelligence/Java/` | Java indexing, resolving, builds, annotations and sources. | [Java course](../course/11-navigate-a-java-project.md) |
| `…/Sources/ReaderIntelligence/Languages/` | Formats, the registry and the provider protocol. | [Architecture](../architecture/README.md#the-language-package) |
| `…/Sources/ReaderIntelligence/Libraries/` | HTTPS transport, archives and library locations. | [Architecture](../architecture/README.md#failure-model) |
| `…/Sources/ReaderIntelligence/Python/` | Python indexing, resolving, projects, frameworks and sources. | [Python course](../course/12-navigate-a-python-project.md) |
| `…/Sources/ReaderIntelligence/Support/` | Source cursor, patterns, TOML and hashes. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| `…/Sources/ReaderIntelligence/Swift/` | Swift lexing, indexing, upstream source and Apple documentation. | [Swift course](../course/09-navigate-swift-and-apple-code.md) |
| `…/Sources/ReaderIntelligence/Symbols/` | Declarations, references, outlines and navigation results. | [Architecture](../architecture/README.md#interfaces-and-contracts) |
| `…/Sources/ReaderIntelligence/Workspace/` | File listing, index building and questions about a workspace. | [Folder course](../course/01-open-a-files-folder.md), [architecture](../architecture/README.md#index-a-workspace) |
| `…/Tests/ReaderIntelligenceTests/` | Tests, in the same folders as the sources. | [Architecture](../architecture/README.md#quality) |
| `Scripts/` | Native build phase, license check and its tests. | [Deployment](../deploy/README.md#pipeline) |

`…` stands for `Packages/ReaderIntelligence`.
