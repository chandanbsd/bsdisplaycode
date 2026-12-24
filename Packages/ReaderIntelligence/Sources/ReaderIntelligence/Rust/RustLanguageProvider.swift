import Foundation

/// Rust source, colored and indexed from the tokens of `RustLexer`.
public struct RustLanguageProvider: LanguageProvider {
    public let descriptor = LanguageRegistry.builtIn.descriptor(for: .rust)!

    public init() {}

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        RustIndexer.index(source: source, path: path, contentHash: contentHash)
    }

    public func highlight(_ source: String) -> [HighlightSpan] {
        let tokens = RustLexer.tokenize(source)
        let list = TokenList(tokens.filter { !$0.isComment })
        let comments = tokens.filter(\.isComment).map { HighlightSpan($0.range, role: .comment) }
        let attributes = Self.attributes(in: list)
        var bracketIsCall: [Bool] = []
        let code = list.indices.compactMap { index -> HighlightSpan? in
            let token = list[index]
            if token.kind == .punctuation {
                if list.isOpenBracket(index) { bracketIsCall.append(token.text == "(" && list.isIdentifier(index - 1)) }
                if [")", "]", "}"].contains(token.text) { _ = bracketIsCall.popLast() }
            }
            if attributes.contains(index) {
                return HighlightSpan(token.range, role: .directive, isLink: token.kind == .identifier)
            }
            return Self.span(at: index, in: list, isArgument: bracketIsCall.last == true)
        }
        return (code + comments).sorted { $0.offset < $1.offset }
    }

    /// The tokens of each `#[...]`, from the `#` to the end of the attribute's name.
    private static func attributes(in list: TokenList) -> Set<Int> {
        var found: Set<Int> = []
        for index in list.indices where list.isAt(index, "#") {
            let bracket = list.isAt(index + 1, "!") ? index + 2 : index + 1
            guard list.isAt(bracket, "[") else { continue }
            var end = bracket + 1
            while list.isIdentifier(end) || list.isAt(end, "::") || list.isAt(end, "unsafe") { end += 1 }
            found.formUnion(index..<end)
        }
        return found
    }

    private static func span(at index: Int, in list: TokenList, isArgument: Bool) -> HighlightSpan? {
        let token = list[index]
        switch token.kind {
        case .keyword: return HighlightSpan(token.range, role: .keyword)
        case .controlKeyword: return HighlightSpan(token.range, role: .controlKeyword)
        case .number: return HighlightSpan(token.range, role: .number)
        case .lifetime: return HighlightSpan(token.range, role: .type)
        case .string: return HighlightSpan(token.range, role: .string, isLink: isArgument && namesSomething(at: index, in: list))
        case .identifier: return HighlightSpan(token.range, role: role(at: index, in: list), isLink: !RustStandardNames.primitives.contains(token.text))
        case .comment, .documentation: return HighlightSpan(token.range, role: .comment)
        case .punctuation: return nil
        }
    }

    /// A short string that is a whole argument may be a route, a template or a path that a framework rule follows.
    private static func namesSomething(at index: Int, in list: TokenList) -> Bool {
        let token = list[index]
        let isWhole = ["(", ",", "="].contains(list.text(index - 1)) && [")", ","].contains(list.text(index + 1))
        return isWhole && token.isRustString && (3...100).contains(token.range.length)
            && !token.text.contains(where: \.isWhitespace)
    }

    private static func role(at index: Int, in list: TokenList) -> SyntaxRole {
        let text = list.text(index)
        if RustStandardNames.primitives.contains(text) || ["struct", "enum", "trait", "type", "union"].contains(list.text(index - 1)) {
            return .type
        }
        if list.isAt(index - 1, "fn") || (list.isAt(index + 1, "!") && list.isOpenBracket(index + 2)) { return .method }
        // `LIMIT` is a constant, and `T` and `Order` are types.
        if text.first?.isUppercase == true, text.count == 1 || text.contains(where: \.isLowercase) { return .type }
        let isCall = list.isAt(index + 1, "(") || (list.isAt(index + 1, "::") && list.isAt(index + 2, "<"))
        return isCall ? .method : .identifier
    }
}
