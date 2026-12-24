import Foundation

/// Lua source, colored from the tokens of `LuaLexer` and indexed by `LuaIndexer`.
public struct LuaLanguageProvider: LanguageProvider {
    public let descriptor = LanguageRegistry.builtIn.descriptor(for: .lua)!

    public init() {}

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        LuaIndexer.index(source: source, path: path, contentHash: contentHash)
    }

    public func highlight(_ source: String) -> [HighlightSpan] {
        let tokens = LuaLexer.tokenize(source)
        let file = index(source: source, path: "", contentHash: "")
        // What the index has a reference for can be followed. A string in quotes is followed from its first quote.
        var links = Set(file.references.map(\.range.offset))
        for argument in (file.lua?.callSites ?? []).flatMap(\.arguments) where argument.kind == .string {
            // A route, template or file that a rule may read.
            if (3...100).contains(argument.range.length), !argument.value.contains(where: \.isWhitespace) { links.insert(argument.range.offset) }
        }
        let code = tokens.filter { !$0.isComment }
        let list = TokenList(code)
        let spans = code.indices.compactMap { index -> HighlightSpan? in
            let token = code[index]
            let isLink = links.contains(token.range.offset) || (token.kind == .string && links.contains(token.range.offset + 1))
            let role: SyntaxRole
            switch token.kind {
            case .keyword: role = .keyword
            case .controlKeyword: role = .controlKeyword
            case .string: role = .string
            case .number: role = .number
            case .identifier: role = Self.role(at: index, in: list)
            default: return nil
            }
            return HighlightSpan(token.range, role: role, isLink: isLink)
        }
        return (spans + tokens.filter(\.isComment).map { HighlightSpan($0.range, role: .comment) }).sorted { $0.offset < $1.offset }
    }

    private static func role(at index: Int, in list: TokenList) -> SyntaxRole {
        if list.text(index) == "self" { return .keyword }
        let isCalled = list.isAt(index + 1, "(") || list.isAt(index + 1, "{") || list.kind(index + 1) == .string
        // `name = function` declares one.
        let isAssigned = list.isAt(index + 1, "=") && list.isAt(index + 2, "function")
        return isCalled || isAssigned || (list.isAt(index - 1, "function") && !list.isAt(index + 1, ".") && !list.isAt(index + 1, ":"))
            ? .method : .identifier
    }
}
