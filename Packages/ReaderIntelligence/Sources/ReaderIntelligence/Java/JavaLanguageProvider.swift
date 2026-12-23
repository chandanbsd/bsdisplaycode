import Foundation

/// Java source, colored and indexed from the tokens of `JavaLexer`.
public struct JavaLanguageProvider: LanguageProvider {
    public let descriptor = LanguageRegistry.builtIn.descriptor(for: .java)!

    public init() {}

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        JavaIndexer.index(source: source, path: path, contentHash: contentHash)
    }

    public func highlight(_ source: String) -> [HighlightSpan] {
        let tokens = JavaLexer.tokenize(source)
        return tokens.indices.compactMap { index in
            let token = tokens[index]
            switch token.kind {
            case .keyword: return HighlightSpan(token.range, role: .keyword)
            case .controlKeyword: return HighlightSpan(token.range, role: .controlKeyword)
            case .number: return HighlightSpan(token.range, role: .number)
            case .comment: return HighlightSpan(token.range, role: .comment)
            case .string:
                // The first argument of a call may name a template or resource that a framework rule follows.
                let isFirstArgument = index > 0 && tokens[index - 1].text == "("
                return HighlightSpan(token.range, role: .string, isLink: isFirstArgument)
            case .identifier:
                let isCall = index + 1 < tokens.count && tokens[index + 1].text == "("
                let role: SyntaxRole = token.text.first?.isUppercase == true ? .type : isCall ? .method : .identifier
                return HighlightSpan(token.range, role: role, isLink: true)
            case .punctuation: return nil
            }
        }
    }
}
