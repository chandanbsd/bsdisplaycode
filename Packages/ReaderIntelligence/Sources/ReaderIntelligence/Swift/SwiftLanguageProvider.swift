import Foundation

/// Swift source, colored and indexed from the tokens of `SwiftLexer`.
public struct SwiftLanguageProvider: LanguageProvider {
    public let descriptor = LanguageRegistry.builtIn.descriptor(for: .swift)!

    public init() {}

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        SwiftIndexer.index(source: source, path: path, contentHash: contentHash)
    }

    public func highlight(_ source: String) -> [HighlightSpan] {
        let tokens = SwiftLexer.tokenize(source).filter { $0.kind != .newline }
        return tokens.indices.compactMap { index in
            let token = tokens[index]
            switch token.kind {
            case .keyword: return HighlightSpan(token.range, role: .keyword)
            case .controlKeyword: return HighlightSpan(token.range, role: .controlKeyword)
            case .directive, .attribute: return HighlightSpan(token.range, role: .directive)
            case .macro: return HighlightSpan(token.range, role: .directive, isLink: true)
            case .string: return HighlightSpan(token.range, role: .string)
            case .number: return HighlightSpan(token.range, role: .number)
            case .comment, .documentation: return HighlightSpan(token.range, role: .comment)
            case .identifier:
                let role = Self.role(
                    of: token, after: index > 0 ? tokens[index - 1] : nil,
                    before: index + 1 < tokens.count ? tokens[index + 1] : nil
                )
                return HighlightSpan(token.range, role: role, isLink: true)
            case .punctuation, .newline: return nil
            }
        }
    }

    private static let typeIntroducers: Set<String> = [
        "actor", "associatedtype", "class", "enum", "extension", "import", "protocol", "struct", "typealias",
    ]

    /// Judged from the neighbouring tokens and Swift's naming convention, without resolving the name.
    private static func role(of token: SwiftToken, after previous: SwiftToken?, before next: SwiftToken?) -> SyntaxRole {
        if let previous, previous.kind == .keyword {
            if previous.text == "func" { return .method }
            if typeIntroducers.contains(previous.text) { return .type }
        }
        if token.name.first?.isUppercase == true { return .type }
        return next?.isPunctuation("(") == true ? .method : .identifier
    }
}
