import Foundation

/// C, C++, Objective-C, Objective-C++ and Metal source, colored and indexed from the tokens of `CFamilyLexer`.
public struct CFamilyLanguageProvider: LanguageProvider {
    public let descriptor: LanguageDescriptor

    /// - Parameter languageID: One of the C-family languages in `LanguageRegistry.builtIn`.
    public init(languageID: LanguageID) {
        descriptor = LanguageRegistry.builtIn.descriptor(for: languageID) ?? LanguageDescriptor(id: languageID)
    }

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        CFamilyIndexer.index(source: source, path: path, contentHash: contentHash, language: descriptor.id)
    }

    public func highlight(_ source: String) -> [HighlightSpan] {
        let tokens = CFamilyLexer.tokenize(source).filter { $0.kind != .newline }
        return tokens.indices.compactMap { index in
            let token = tokens[index]
            switch token.kind {
            case .keyword: return HighlightSpan(token.range, role: .keyword)
            case .controlKeyword: return HighlightSpan(token.range, role: .controlKeyword)
            case .directive: return HighlightSpan(token.range, role: .directive)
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
        "@class", "@implementation", "@interface", "@protocol", "class", "enum", "namespace", "struct", "union",
    ]

    private static func role(of token: CFamilyToken, after previous: CFamilyToken?, before next: CFamilyToken?) -> SyntaxRole {
        if let previous, typeIntroducers.contains(previous.text) { return .type }
        if next?.isPunctuation("(") == true { return .method }
        // A single capital, such as `T` or `X`, is as often a macro parameter as a type.
        return token.text.count > 1 && token.text.first?.isUppercase == true ? .type : .identifier
    }
}
