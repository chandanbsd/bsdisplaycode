import Foundation

/// Elixir source and its templates, colored and indexed from the tokens of `ElixirLexer`.
public struct ElixirLanguageProvider: LanguageProvider {
    public let descriptor: LanguageDescriptor

    public init(languageID: LanguageID = .elixir) {
        descriptor = LanguageRegistry.builtIn.descriptor(for: languageID)!
    }

    private var isTemplate: Bool { descriptor.id != .elixir }

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        ElixirIndexer.index(source: source, path: path, language: descriptor.id, contentHash: contentHash)
    }

    public func highlight(_ source: String) -> [HighlightSpan] {
        let tokens = ElixirLexer.tokenize(source, isTemplate: isTemplate, readsBraces: descriptor.id != .eex)
        let file = index(source: source, path: "", contentHash: "")
        // What the index has a reference for can be followed, and so can what a rule may read.
        let links = Set(file.references.map(\.range.offset)).union(Self.literals(in: file.elixir?.callSites ?? []))
        // A call without parentheses looks like a variable, and the index tells them apart.
        let calls = Set(file.references.filter { $0.kind == .call }.map(\.range.offset))
        let code = tokens.filter { $0.kind != .comment && $0.kind != .lineEnd }
        let spans = code.indices.compactMap { index in Self.span(at: index, in: code, links: links, calls: calls) }
        let comments = tokens.filter { $0.kind == .comment }.map { HighlightSpan($0.range, role: .comment) }
        return (spans + comments).sorted { $0.offset < $1.offset }
    }

    /// The strings that a framework rule may follow: any that is short and has no blanks. Atoms are everywhere, so only
    /// those count that a call takes which a built-in rule is about.
    private static func literals(in calls: [CallSite]) -> [Int] {
        calls.flatMap { call in
            call.arguments.filter { argument in
                guard argument.kind == .string else { return false }
                return ruledCalls.contains(SymbolTable.baseName(of: call.callee))
                    || (argument.value.count > 1 && !argument.value.contains(where: \.isWhitespace) && argument.range.length == argument.value.utf16.count + 2)
            }.map(\.range.offset)
        }
    }

    private static let ruledCalls = Set(
        FrameworkRuleEngine.builtInPacks.flatMap(\.relations).filter { $0.language == .elixir }.flatMap(\.callees).map(SymbolTable.baseName)
    )

    private static func span(at index: Int, in tokens: [ElixirToken], links: Set<Int>, calls: Set<Int>) -> HighlightSpan? {
        let token = tokens[index]
        let role: SyntaxRole
        switch token.kind {
        case .keyword: role = ElixirNames.controlWords.contains(token.text) ? .controlKeyword : .keyword
        case .identifier:
            let found = self.role(ofName: index, in: tokens)
            role = found == .identifier && calls.contains(token.range.offset) ? .method : found
        case .alias: role = .type
        case .atom: role = .keyword
        case .key, .tagAttribute: role = .identifier
        case .attribute: role = ElixirNames.reservedAttributes.contains(String(token.text.dropFirst())) ? .directive : .identifier
        case .string, .stringPart, .templateStart, .templateEnd: role = isDocumentation(index, in: tokens) ? .comment : .string
        case .number: role = .number
        case .component: role = .method
        case .tag: role = .keyword
        case .comment, .lineEnd, .punctuation: return nil
        }
        return HighlightSpan(token.range, role: role, isLink: links.contains(token.range.offset))
    }

    private static func isDocumentation(_ index: Int, in tokens: [ElixirToken]) -> Bool {
        index > 0 && ["@doc", "@moduledoc", "@typedoc"].contains(tokens[index - 1].text)
    }

    private static func role(ofName index: Int, in tokens: [ElixirToken]) -> SyntaxRole {
        let name = tokens[index].text
        let isMember = index > 0 && tokens[index - 1].text == "." && tokens[index - 1].kind == .punctuation
        if !isMember {
            if ElixirNames.controlWords.contains(name) { return .controlKeyword }
            if ElixirNames.keywordMacros.contains(name) || name.hasPrefix("__") { return .keyword }
        }
        let isDeclared = index > 0 && tokens[index - 1].kind == .identifier && ElixirNames.definitions.contains(tokens[index - 1].text)
        guard index + 1 < tokens.count else { return isDeclared ? .method : .identifier }
        let next = tokens[index + 1]
        return isDeclared || (next.text == "(" && next.kind == .punctuation && !next.hasSpaceBefore) ? .method : .identifier
    }
}
