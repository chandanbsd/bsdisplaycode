import Foundation

/// Go source, colored and indexed from the tokens of `GoLexer`.
public struct GoLanguageProvider: LanguageProvider {
    public let descriptor = LanguageRegistry.builtIn.descriptor(for: .go)!

    public init() {}

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        GoIndexer.index(source: source, path: path, contentHash: contentHash)
    }

    public func highlight(_ source: String) -> [HighlightSpan] {
        // The semicolons that Go adds have no text to color.
        let tokens = GoLexer.tokenize(source).filter { $0.range.length > 0 }
        let list = TokenList(tokens.filter { !$0.isComment })
        let comments = tokens.filter(\.isComment).map { token in
            // `//go:embed` and `//go:build` instruct the compiler.
            HighlightSpan(token.range, role: token.text.hasPrefix("//go:") ? .directive : .comment)
        }
        var bracketIsCall: [Bool] = []
        let imports = Self.importPaths(in: list)
        let code = list.indices.compactMap { index -> HighlightSpan? in
            let token = list[index]
            if token.kind == .punctuation {
                if list.isOpenBracket(index) { bracketIsCall.append(token.text == "(" && list.isIdentifier(index - 1)) }
                if [")", "]", "}"].contains(token.text) { _ = bracketIsCall.popLast() }
            }
            let isLink = imports.contains(index) || Self.namesSomething(at: index, in: list, isArgument: bracketIsCall.last == true)
            return Self.span(at: index, in: list, isLink: isLink)
        }
        return (code + comments).sorted { $0.offset < $1.offset }
    }

    private static func importPaths(in list: TokenList) -> Set<Int> {
        var found: Set<Int> = []
        for index in list.indices where list.isAt(index, "import") {
            let end = list.isAt(index + 1, "(") ? list.close(of: index + 1, limit: list.count) : min(index + 3, list.count)
            found.formUnion((index + 1..<max(end, index + 1)).filter { list[$0].isGoString })
        }
        return found
    }

    /// Whether a string may be a route, template or field that a framework rule follows: a short one that is a whole
    /// argument, or a field tag with options.
    private static func namesSomething(at index: Int, in list: TokenList, isArgument: Bool) -> Bool {
        let token = list[index]
        guard token.isGoString else { return false }
        if token.text.hasPrefix("`"), token.text.contains(":\""), !["(", ",", "="].contains(list.text(index - 1)) {
            return token.text.components(separatedBy: ":\"").dropFirst().contains { $0.prefix { $0 != "\"" }.contains(":") }
        }
        let isWhole = ["(", ","].contains(list.text(index - 1)) && [")", ","].contains(list.text(index + 1))
        // `"GET /orders"` is a route with its method.
        return isArgument && isWhole && (3...100).contains(token.range.length)
            && token.text.filter(\.isWhitespace).count <= 1 && (!token.text.contains(" ") || token.text.contains(" /"))
    }

    private static func span(at index: Int, in list: TokenList, isLink: Bool) -> HighlightSpan? {
        let token = list[index]
        switch token.kind {
        case .keyword: return HighlightSpan(token.range, role: .keyword)
        case .controlKeyword: return HighlightSpan(token.range, role: .controlKeyword)
        case .number: return HighlightSpan(token.range, role: .number)
        case .string: return HighlightSpan(token.range, role: .string, isLink: isLink)
        case .identifier: return HighlightSpan(token.range, role: role(at: index, in: list), isLink: token.text != "_")
        default: return nil
        }
    }

    private static func role(at index: Int, in list: TokenList) -> SyntaxRole {
        let text = list.text(index)
        if ["true", "false", "nil", "iota"].contains(text) { return .keyword }
        if GoBuiltins.types.contains(text) || list.isAt(index - 1, "type") { return .type }
        if list.isAt(index + 1, "(") { return .method }
        // A capital only means exported, so a type is known by where it stands.
        let isAfterType = ["*", "]", "chan", "&"].contains(list.text(index - 1)) || list.isAt(index + 1, "{")
        return isAfterType && text.first?.isUppercase == true ? .type : .identifier
    }
}
