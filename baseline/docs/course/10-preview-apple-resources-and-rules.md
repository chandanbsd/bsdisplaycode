# Preview Apple resources and framework rules
covers: inspecting Apple resources and property lists in Preview or Source mode, following literal framework calls to files, and importing or removing declarative JSON rule packs

## The flow

```mermaid
flowchart LR
    Resource[Open an asset catalog, strings file or property list] --> Mode{Preview or Source}
    Mode -->|Preview| Preview[ResourcePreviewView]
    Mode -->|Source| Text[CodeTextView]
    Tap["Tap Image in Image(&quot;Logo&quot;)"] --> Rule{A rule for this call?}
    Rule -->|No| Symbols[Symbol lookup]
    Rule -->|Yes, plain literal| Match[Match the rule's patterns with workspace files]
    Rule -->|Yes, computed| Reason[Reason in an alert]
    Import[Import Rule Pack] --> Validate[Validate]
    Validate --> Store[FrameworkRuleStore]
    Store --> Rule
```

Rules are data. They connect a literal to files of the workspace and cannot do anything else. [Preview flow](../architecture/README.md#preview-an-apple-resource-or-property-list), [rule pack flow](../architecture/README.md#manage-declarative-framework-rule-packs)

## Walkthrough

1. Whether a file has a preview is a capability of its format in the language registry. `LanguageCapabilities` is an `OptionSet`, Swift's type for a set of flags.

   ```swift
   LanguageDescriptor(
       id: .stringCatalog,
       fileExtensions: ["xcstrings"],
       symbolImageName: "globe",
       capabilities: [.resourcePreview]
   ),
   ```

   [Built-in languages](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Languages/BuiltInLanguages.swift)
2. `ResourcePreviewView` shows colors and images of an asset catalog, a searchable list for strings, and a tree for property lists. An image is shown only if it lies beside its `Contents.json` inside the workspace. [Resource preview](../../../App/Views/Reading/ResourcePreviewView.swift), [parsers](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Apple/AppleProjectParsers.swift)
3. While indexing, `SwiftIndexer` records each call with its first argument. Only a plain string without interpolation becomes a `literalValue`. [Call site](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Symbols/FrameworkCallSite.swift)
4. When a name is followed, rules are asked before symbols. The built-in Apple packs are SwiftUI, UIKit, AppKit, Foundation, and Core Data & SwiftData. A rule names the call and where its files are:

   ```swift
   FrameworkConventionRule(
       id: "swiftui.image-asset",
       description: "SwiftUI Image asset",
       languages: [.swift],
       callName: "Image",
       targetPatterns: ["**/*.xcassets/**/{value}.imageset/Contents.json"]
   ),
   ```

   `**/` stands for any folders and `*` for part of one name. [Apple packs](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Apple/AppleFrameworkPacks.swift), [engine](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRuleEngine.swift)
5. An imported pack is decoded and always marked as imported, whatever it claims. The validator then returns every problem as a sentence: size, names, patterns, and a schema version that is not `1`, `2` or `3`. [Validator](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRuleValidator.swift)
6. `FrameworkRuleStore` changes a copy, writes the file and only then uses the copy. If the write fails, the rules stay as they were.

   ```swift
   var updated = engine
   let pack = try updated.importPack(from: data)
   ```

   `FrameworkRuleEngine` is a `struct`, so `updated` is a real copy. [Rule store](../../../Packages/ReaderIntelligence/Sources/ReaderIntelligence/Frameworks/FrameworkRuleStore.swift)
7. Version 2 of the schema adds `relations` for literals that name declarations. The Python packs use them, as [Navigate a Python project](12-navigate-a-python-project.md) shows. Version 3 lets relations read [Rust](13-navigate-a-rust-project.md) and [Go](14-navigate-a-go-project.md), adds the `field` kind and the transforms `snakeCase` and `plural`, and adds `results`, the types that a framework's functions return. A relation without a `language` is about Python, so a version 2 pack means what it did before.

## Alternatives and why this one

- Rules could be scripts or plugins. [ADR 0001](../../adr/0001-framework-rules-are-versioned-data.md) decides against it: packs contain only data, so support for frameworks can grow without an app release and without trusting what is imported.
- The schema could simply change. The same ADR requires that older packs keep loading, so packs of versions 1 and 2 are read exactly as before.

## Pitfalls and failure modes

- `Image(name)` gives an alert that the argument is computed. When a rule matches, it has the last word, even when it finds nothing.
- A literal with `..`, `*`, a backslash or a leading `/` is refused.
- A rule in a pack must list `transforms` and `destinationKind` too. Without them, decoding fails and the alert only says that data is missing.
- `rules` have no effect on Python, Rust and Go code, whatever their `languages` say. Only `relations` are asked there.
- An imported pack always appears under **Frameworks**, because the reader chose it. Built-in packs appear when an import, file name or path points to them.
- Built-in Apple rules apply even when their framework is not listed, because the engine looks at the call and the language only.
- An image that is not in the snapshot shows a note in its place. Storyboards, XIBs and Core Data models open as source.

## Practice

- Trace `Image("Hero")` when two catalogs have `Hero.imageset`. Expected answer: **Choose Destination** with both.
- Trace importing a pack with the pattern `../secrets.json`. Expected answer: **Rule Pack Error** about parent directory traversal, and nothing is written.
- Trace importing a pack with `"schemaVersion": 1` and a `relations` list. Expected answer: it is refused, because relations need version 2. With a `"language": "go"` in a relation they need version 3.
