import Foundation

/// Records the declarations, references and facts in one Go file. It reads source as text: nothing is built or
/// generated, and files for every platform are read alike.
struct GoIndexer {
    /// `SymbolReference.qualifier` for a member whose receiver has no expression the resolver can follow.
    static let unknownReceiver = "?"

    /// - Parameter readsBodies: Whether to read what is inside functions. A library is only asked for what others can
    ///   name.
    static func index(
        source: String, path: String, contentHash: String, readsBodies: Bool = true
    ) -> FileIndexSnapshot {
        var indexer = GoIndexer(source: source, path: path, readsBodies: readsBodies)
        indexer.readFile()
        return FileIndexSnapshot(
            filePath: path, language: .go, contentHash: contentHash, declarations: indexer.declarations,
            references: readsBodies ? indexer.references : [], imports: indexer.facts.imports.map(\.path), go: indexer.facts
        )
    }

    let list: TokenList
    let path: String
    let readsBodies: Bool
    /// Every reader that can call itself checks this first.
    let stack = StackSpace()
    private let units: [UInt16]
    private let documentation: [Int: String]

    /// Qualified name of the function or type that is being read. Empty for the file itself.
    var scope = ""
    /// The token index where names declared in the innermost block stop being visible.
    var blockEnd: Int
    /// The names declared so far in the innermost block, which `:=` can use again.
    var blockNames: Set<String> = []
    var declarations: [SymbolDeclaration] = []
    var references: [SymbolReference] = []
    var facts = GoFileFacts()
    /// The callee offsets of the calls in `facts.callSites`, which later calls can be chained on.
    var recordedCalls: Set<Int> = []

    private init(source: String, path: String, readsBodies: Bool) {
        self.path = path
        self.readsBodies = readsBodies
        units = Array(source.utf16)
        let (code, documentation) = Self.separateComments(GoLexer.tokenize(source))
        list = TokenList(code)
        self.documentation = documentation
        blockEnd = code.count
    }

    /// Documentation is the comment right above a declaration, with no empty line between them.
    private static func separateComments(_ tokens: [CodeToken]) -> (code: [CodeToken], documentation: [Int: String]) {
        var code: [CodeToken] = []
        var documentation: [Int: String] = [:]
        var comments: [String] = []
        var nextLine = 0
        for token in tokens {
            if token.isComment {
                // A comment after code on the same line is about that code.
                if token.range.line == code.last?.range.line { continue }
                if token.range.line != nextLine { comments = [] }
                comments.append(cleaned(token.text))
                nextLine = token.range.line + token.text.count { $0 == "\n" || $0 == "\r\n" } + 1
            } else {
                if !comments.isEmpty, token.range.line == nextLine {
                    let text = comments.filter { !$0.hasPrefix("\u{0}") }.joined(separator: "\n")
                    if !text.isEmpty { documentation[code.count] = text }
                }
                if token.range.length > 0 { comments = [] }
                code.append(token)
            }
        }
        return (code, documentation)
    }

    /// The text of a comment. One that instructs a tool, such as `//go:embed`, starts with a null character.
    private static func cleaned(_ comment: String) -> String {
        if comment.hasPrefix("//") {
            let text = comment.dropFirst(2)
            if text.hasPrefix("go:") || text.hasPrefix("nolint") { return "\u{0}" }
            return String(text.first == " " ? text.dropFirst() : text)
        }
        return comment.dropFirst(2).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Recording

    var enclosingSymbol: String? { scope.isEmpty ? nil : scope }

    /// Source text on one line, for a signature.
    func sourceText(_ range: Range<Int>, limit: Int = 240) -> String {
        let range = range.clamped(to: list.indices)
        guard !range.isEmpty else { return "" }
        let span = list.range(range)
        let text = String(decoding: units[span.offset..<span.end], as: UTF16.self)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > limit ? "\(text.prefix(limit))…" : text
    }

    /// - Parameters:
    ///   - owner: The type or function it belongs to, when that is not the current scope.
    ///   - comment: The index of the token its documentation stands above.
    @discardableResult
    mutating func declare(
        _ index: Int, as kind: SymbolKind, name: String? = nil, owner: String? = nil, signature: Range<Int>, comment: Int? = nil,
        modifiers: [String] = []
    ) -> SymbolDeclaration {
        let owner = owner ?? enclosingSymbol
        let declaration = SymbolDeclaration(
            name: name ?? list.text(index), kind: kind, language: .go, filePath: path, range: list[index].range,
            enclosingSymbol: owner, signature: sourceText(signature),
            documentation: documentation[comment ?? index], modifiers: modifiers
        )
        declarations.append(declaration)
        return declaration
    }

    func documentation(at index: Int) -> String? { documentation[index] }

    mutating func refer(to index: Int, as kind: ReferenceKind, qualifier: String? = nil) {
        guard list.text(index) != "_" else { return }
        references.append(SymbolReference(
            name: list.text(index), filePath: path, range: list[index].range, enclosingSymbol: enclosingSymbol, kind: kind,
            qualifier: qualifier
        ))
    }

    mutating func bind(
        _ index: Int, as kind: GoFileFacts.Binding.Kind, visible: Range<Int>, type: String? = nil, value: String? = nil
    ) {
        guard list.isIdentifier(index), list.text(index) != "_" else { return }
        if kind == .parameter || kind == .variable { blockNames.insert(list.text(index)) }
        facts.bindings.append(GoFileFacts.Binding(
            name: list.text(index), kind: kind, range: list[index].range, visibleFrom: visible.lowerBound,
            visibleTo: max(visible.lowerBound, visible.upperBound), type: type, value: value
        ))
    }

    /// Reads a block, whose names are its own.
    ///
    /// - Parameter end: The token index where the block ends.
    mutating func readingBlock(to end: Int, _ body: (inout GoIndexer) -> Void) {
        let outer = (blockEnd, blockNames)
        (blockEnd, blockNames) = (end, [])
        body(&self)
        (blockEnd, blockNames) = outer
    }

    /// The offsets from a token to the end of the innermost block.
    func visible(from index: Int) -> Range<Int> {
        list.offset(index)..<max(list.offset(index), list.offset(blockEnd))
    }

    /// The end of the statement at `index`: its `;`, or `limit`.
    func statementEnd(from index: Int, limit: Int) -> Int {
        list.firstIndex(in: min(index, limit)..<limit) { list.isAt($0, ";") } ?? limit
    }
}
