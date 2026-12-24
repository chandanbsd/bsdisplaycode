import Foundation

/// Colors project, configuration and resource formats, which have no declarations to index.
enum ConfigHighlighter {
    static func highlight(_ source: String, as language: LanguageID) -> [HighlightSpan] {
        switch language {
        case .xcconfig: LineHighlighter.xcconfig(source)
        case .ini: LineHighlighter.ini(source)
        case .requirements: LineHighlighter.requirements(source)
        case .goModule: LineHighlighter.goModule(source)
        case .toml, .lockfile, .rustToolchain: TOMLHighlighter.highlight(source)
        case .json, .assetCatalog, .stringCatalog: PatternHighlighter.json.highlight(source)
        case .xml, .maven, .plist, .stringsDict, .entitlements, .privacyManifest, .xcodeScheme, .xcodeWorkspace,
             .storyboard, .xib, .coreDataModel:
            PatternHighlighter.xml.highlight(source)
        default: []
        }
    }
}
