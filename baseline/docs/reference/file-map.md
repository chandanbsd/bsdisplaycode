# File map
covers: the roles of the app, native, build, and baseline folders in the repository

## Folders

| Path | What it holds | Explained in |
| --- | --- | --- |
| `.github/` | GitHub repository workflow configuration. | [Deployment](../deploy/README.md#pipeline) |
| `.github/workflows/` | Baseline validation workflow. | [Deployment](../deploy/README.md#pipeline) |
| `App/` | SwiftUI and native reading views, resource previews, framework rules UI, symbol details, reader themes, pane routing and reading positions, `WorkspaceIntelligence`, file indexing, repository storage, package download calls, the decompiling choice and the privacy manifest. | [Architecture](../architecture/README.md#components), [Split View](../course/06-read-in-split-view.md), [Swift & Apple](../course/09-navigate-swift-and-apple-code.md), [resources & rules](../course/10-preview-apple-resources-and-rules.md) |
| `App/Assets.xcassets/` | Asset catalog holding the app icon. | [App icon files](../../../App/Assets.xcassets/AppIcon.appiconset/Contents.json) |
| `App/Assets.xcassets/AppIcon.appiconset/` | App icon image and its catalog entry. | [App icon files](../../../App/Assets.xcassets/AppIcon.appiconset/Contents.json) |
| `assets/` | Image used in the root README. | [Root README](../../../README.md) |
| `assets/logo/` | Source drawing of the app icon and a PNG of it. | [Design system](../../design-system/README.md) |
| `baseline/` | Baseline framework configuration, checks and project documentation. | [Baseline instructions](../../baseline.md) |
| `baseline/adr/` | Architectural decision template and decision location. | [Baseline instructions](../../baseline.md) |
| `baseline/design-system/` | The desired state of the app's look: the icon, themes and their colors. | [Design system](../../design-system/README.md) |
| `baseline/design-system/renders/` | HTML preview of the code themes. | [Design system](../../design-system/README.md) |
| `baseline/desired-state/` | Baseline desired-state file location. | [Baseline instructions](../../baseline.md) |
| `baseline/docs/` | Repository documentation and learning paths. | [Architecture](../architecture/README.md), [course](../course/README.md) |
| `baseline/docs/architecture/` | Component, data and flow diagrams. | [Architecture](../architecture/README.md) |
| `baseline/docs/course/` | Implementation walkthroughs grouped by reader outcome. | [Course](../course/README.md) |
| `baseline/docs/deploy/` | Build topology, configuration and runbook. | [Deployment](../deploy/README.md) |
| `baseline/docs/features/` | User-facing reading and library features. | [Features](../features/README.md) |
| `baseline/docs/reference/` | Term and folder lookup. | [Glossary](glossary.md) |
| `baseline/standards/` | Coding standard template and standard location. | [Baseline instructions](../../baseline.md) |
| `BSDisplayCode.xcodeproj/` | App target, build phases and shared configuration. | [Deployment](../deploy/README.md#pipeline) |
| `BSDisplayCode.xcodeproj/xcshareddata/` | Shared Xcode project metadata. | [Deployment](../deploy/README.md#environments) |
| `BSDisplayCode.xcodeproj/xcshareddata/xcschemes/` | Shared app scheme. | [Deployment](../deploy/README.md#environments) |
| `Native/` | The shared C bridge and the native library source. | [Architecture](../architecture/README.md#interfaces-and-contracts) |
| `Native/Git/` | libgit2 operations, registry-aligned Git tree export and cmark-gfm rendering. | [Architecture](../architecture/README.md#components), [Git course](../course/02-read-a-saved-repository.md) |
| `Native/Semantics/` | The .NET Native AOT project: C-callable exports, project XML reader, symbol resolver, package downloads and library code. | [C# course](../course/03-follow-a-csharp-definition.md), [downloads](../course/07-download-what-a-workspace-needs.md), [library code](../course/08-read-library-code.md) |
| `Packages/` | Local Swift packages linked by the app. | [Architecture](../architecture/README.md#components) |
| `Packages/ReaderIntelligence/` | Zero-dependency Swift 6 package for language descriptors, registry, indexing, highlighting, Apple project/resource parsing, and declarative framework rules. | [Architecture](../architecture/README.md#components), [Swift & Apple](../course/09-navigate-swift-and-apple-code.md) |
| `Packages/ReaderIntelligence/Sources/` | Source root for the `ReaderIntelligence` library target. | [Architecture](../architecture/README.md#components) |
| `Packages/ReaderIntelligence/Sources/ReaderIntelligence/` | `LanguageRegistry`, `WorkspaceIndex`, `SwiftLexer`, `SwiftLanguageProvider`, `SwiftIndexer`, `CFamilyLanguageProvider`, `ConfigHighlighter`, `AppleProjectParsers`, and `FrameworkRuleEngine`. | [Swift & Apple](../course/09-navigate-swift-and-apple-code.md), [resources & rules](../course/10-preview-apple-resources-and-rules.md) |
| `Packages/ReaderIntelligence/Tests/` | Test root for `ReaderIntelligence`. | [Deployment](../deploy/README.md#deploying-and-rolling-back) |
| `Packages/ReaderIntelligence/Tests/ReaderIntelligenceTests/` | Unit tests, integration tests, and the 500-file Swift indexing benchmark. | [Architecture quality](../architecture/README.md#quality), [deployment](../deploy/README.md#deploying-and-rolling-back) |
| `Scripts/` | Xcode build phase script for C libraries, the managed framework and bundled license/notice resources, plus the Apache 2.0 / third-party inventory checker (`check-licenses.py`) and its unit tests. | [Deployment](../deploy/README.md#pipeline) |
