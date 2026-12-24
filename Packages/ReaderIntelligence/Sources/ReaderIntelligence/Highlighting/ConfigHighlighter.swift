import Foundation

/// Colors project, configuration and resource formats, which have no declarations to index.
enum ConfigHighlighter {
    static func highlight(_ source: String, as language: LanguageID) -> [HighlightSpan] {
        switch language {
        case .xcconfig: LineHighlighter.xcconfig(source)
        case .ini: LineHighlighter.ini(source)
        case .requirements: LineHighlighter.requirements(source)
        case .goModule: LineHighlighter.goModule(source)
        case .environment: LineHighlighter.environment(source)
        case .properties: LineHighlighter.properties(source)
        case .ignoreList: LineHighlighter.ignoreList(source)
        case .toolVersions: LineHighlighter.toolVersions(source)
        case .serverConfig: LineHighlighter.serverConfig(source)
        case .hcl: PatternHighlighter.hcl.highlight(source)
        case .shell: PatternHighlighter.shell.highlight(source)
        case .makefile: PatternHighlighter.makefile.highlight(source)
        case .lockfile, .rustToolchain: TOMLHighlighter.highlight(source)
        case .json, .assetCatalog, .stringCatalog: PatternHighlighter.json.highlight(source)
        case .xml, .maven, .plist, .stringsDict, .entitlements, .privacyManifest, .xcodeScheme, .xcodeWorkspace,
             .storyboard, .xib, .coreDataModel:
            PatternHighlighter.xml.highlight(source)
        default: []
        }
    }
}
