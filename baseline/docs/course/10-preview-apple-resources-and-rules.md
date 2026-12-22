# Preview Apple resources and framework rules
covers: inspecting Apple resources and property lists in Preview or Source mode, resolving literal framework call sites, and importing or removing declarative JSON rule packs

## The flow

```mermaid
flowchart LR
    Resource[Open asset catalog, strings, or plist] --> Toggle{Preview default or Source}
    Toggle -->|Preview| PreviewView[ResourcePreviewView]
    Toggle -->|Source| TextView[CodeTextView]
    Code[Tap Image, Color, UIImage, NSLocalizedString, NSPersistentContainer] --> RuleCheck[FrameworkRuleEngine.resolve]
    RuleCheck -->|Plain string literal| Glob[Match relative patterns in workspace]
    RuleCheck -->|Computed or interpolated| Unresolved[Alert explaining computed argument]
    RulesBtn[Rules button] --> Sheet[FrameworkRulesView]
    Sheet -->|Import JSON| Validate[Validate and save to FrameworkRules/]
```

Resource previews stay read-only and fall back cleanly to Source. Framework rules are declarative JSON only, following the [resource preview](../architecture/README.md#preview-an-apple-resource-or-property-list) and [rule pack](../architecture/README.md#manage-declarative-framework-rule-packs) flows.

## Walkthrough

1. `ReaderScreen.supportsResourcePreview` enables the **Preview** / **Source** segmented picker for six language IDs: `.assetCatalog`, `.stringCatalog`, `.strings`, `.plist`, `.entitlements`, and `.privacyManifest`. `ReadingPosition.showsResourceSource` defaults to `false`, so these files open in **Preview**. [SwiftUI screen](../../../App/CodeReaderApp.swift), [reader model](../../../App/ReaderModel.swift)
2. `ResourcePreviewView` renders each format:
   - Asset catalog `Contents.json`: parsed via `AppleProjectParsers.parseAssetCatalogContents` to show color swatches (with hex and alpha) and sibling image previews via `UIImage(contentsOfFile:)`.
   - String catalogs (`.xcstrings`) and legacy `.strings`: parsed via `parseStringCatalog` / `parseLegacyStrings` into a searchable list of keys and translations.
   - Property lists (`.plist`, `.entitlements`, `.xcprivacy`): parsed with Foundation's `PropertyListSerialization` into recursive `DisclosureGroup` rows. [ResourcePreviewView](../../../App/ResourcePreviewView.swift), [AppleProjectParsers](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/AppleProjectParsers.swift)
3. During Swift indexing, `SwiftIndexer.parseCallSite` records `FrameworkCallSite` values for calls. Only plain, uninterpolated string literals (without `\(`) populate `literalValue`. Computed or interpolated arguments leave `literalValue` as `nil`. [SwiftIndexer](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/SwiftIndexer.swift)
4. When a reader taps a call site, `WorkspaceIntelligence.resolve` consults `FrameworkRuleEngine` before the symbol index. Five built-in packs ship in `FrameworkRuleEngine.builtInPacks`: `SwiftUI`, `UIKit`, `AppKit`, `Foundation`, and `Core Data & SwiftData`. Each rule converts its safe glob (`**/` and `*`) into a case-insensitive anchored regex over `workspaceFiles` and returns the three-way `NavigationOutcome`. [FrameworkRuleEngine](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/FrameworkRuleEngine.swift), [WorkspaceIntelligence](../../../App/WorkspaceIntelligence.swift)
5. Tapping **Rules** opens `FrameworkRulesView`. Importing a JSON file runs `FrameworkRuleEngine.validate`, which checks `schemaVersion == 1`, non-empty unique IDs, safe `callName` characters, and relative forward-slash patterns without `..`, backslashes, or `://` URLs. Valid packs are saved to `Application Support/FrameworkRules/` and `WorkspaceIntelligence.prepare` re-runs to refresh `detectedFrameworks`. [FrameworkRulesView](../../../App/FrameworkRulesView.swift), [FrameworkRuleEngine](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/FrameworkRuleEngine.swift)

## Alternatives and why this one

- Executable plugins (JavaScript or Lua) could match dynamic framework calls. **Inferred** rationale for data-only JSON packs and literal-only matching is to stay safe on untrusted repositories and avoid executing arbitrary code inside the iPad sandbox, as reflected in the validation checks and footer text. [FrameworkRulesView](../../../App/FrameworkRulesView.swift), [FrameworkRuleEngine](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/FrameworkRuleEngine.swift)

## Pitfalls and failure modes

- Four formats carry `.resourcePreview` in `LanguageRegistry` (`.stringsdict`, `.storyboard`, `.xib`, `.coreDataModel`) but are not yet in `supportsResourcePreview(_:)`, so they open directly in `CodeTextView`. [LanguageRegistry](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/LanguageRegistry.swift), [SwiftUI screen](../../../App/CodeReaderApp.swift)
- An image asset referenced in `Contents.json` that is missing from the snapshot displays a placeholder message instead of failing the preview. [ResourcePreviewView](../../../App/ResourcePreviewView.swift)
- Computed framework calls such as `Image(iconName)` stay `.unresolved` with an explicit message saying the argument is computed or not a string literal, and literal values containing `..`, leading `/`, or `\` are blocked. [FrameworkRuleEngine](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/FrameworkRuleEngine.swift)
- `persistUserRulePack` replaces `/` with `_` in saved filenames, while `removeRulePack(id:)` deletes `"\(id).json"` without that replacement. A pack ID containing `/` will remain on disk after removal. [WorkspaceIntelligence](../../../App/WorkspaceIntelligence.swift)

## Practice

- Trace tapping `Image("Hero")` when both `App/Assets.xcassets/Hero.imageset/Contents.json` and `Shared/Assets.xcassets/Hero.imageset/Contents.json` exist. Expected outcome is `.ambiguous` with both candidates listed in the **Choose Destination** sheet.
- Trace importing a JSON rule pack whose `targetPatterns` contains `../secrets.json`. Expected outcome is `FrameworkRuleValidationError` rejecting parent directory traversal and showing the **Rule Pack Error** alert.
- Trace opening `App/PrivacyInfo.xcprivacy`. Expected outcome is a collapsible property-list preview tree by default, with a **Source** toggle to view the raw XML.
