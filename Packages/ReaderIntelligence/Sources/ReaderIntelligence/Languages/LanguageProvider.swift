import Foundation

/// Reads one language: colors its source and records its declarations and references.
///
/// Both methods accept any text, including malformed and truncated files, and never run what they read.
public protocol LanguageProvider: Sendable {
    var descriptor: LanguageDescriptor { get }
    func highlight(_ source: String) -> [HighlightSpan]
    func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot
}

extension LanguageRegistry {
    /// The provider for a language the reader analyzes on its own. C# is analyzed by the native library, and
    /// formats without a provider are at most highlighted.
    public func provider(for id: LanguageID) -> (any LanguageProvider)? {
        switch id {
        case .swift: SwiftLanguageProvider()
        case .java: JavaLanguageProvider()
        case .python: PythonLanguageProvider()
        case .rust: RustLanguageProvider()
        case .go: GoLanguageProvider()
        case .elixir, .elixirTemplate, .eex: ElixirLanguageProvider(languageID: id)
        case .lua: LuaLanguageProvider()
        case .yaml, .toml, .dockerfile, .unitFile: ConfigLanguageProvider(languageID: id)
        case .objectiveC, .objectiveCpp, .c, .cpp, .metal: CFamilyLanguageProvider(languageID: id)
        default: nil
        }
    }

    /// Colors source in any format the registry knows, or returns nothing for one it only displays.
    public func highlight(_ source: String, as id: LanguageID) -> [HighlightSpan] {
        provider(for: id)?.highlight(source) ?? ConfigHighlighter.highlight(source, as: id)
    }
}
