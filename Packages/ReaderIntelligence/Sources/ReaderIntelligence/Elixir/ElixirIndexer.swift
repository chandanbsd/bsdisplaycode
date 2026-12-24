import Foundation

/// Records the declarations, references and facts in one Elixir file or template. It reads source as text: no macro is
/// expanded and nothing is run.
struct ElixirIndexer {
    /// `SymbolReference.qualifier` for a member of a value that has no name to follow.
    static let unknownReceiver = "?"
    static let attributeQualifier = "@"
    static let assignQualifier = "@@"
    /// In front of the module whose type, or struct, a name belongs to.
    static let typePrefix = "type:"
    static let structPrefix = "%"

    /// - Parameter readsBodies: Whether to read what is inside functions. A library is only asked for what others can
    ///   name.
    static func index(
        source: String, path: String, language: LanguageID = .elixir, contentHash: String, readsBodies: Bool = true
    ) -> FileIndexSnapshot {
        let isTemplate = language == .elixirTemplate
        let tokens = ElixirLexer.tokenize(source, isTemplate: isTemplate, readsBraces: !path.hasSuffix(".eex"))
        var indexer = ElixirIndexer(tokens: tokens, source: source, path: path, language: language, readsBodies: readsBodies)
        indexer.readBlock(0..<indexer.list.count)
        return FileIndexSnapshot(
            filePath: path, language: language, contentHash: contentHash, declarations: indexer.declarations,
            references: readsBodies ? indexer.references : [],
            imports: Array(Set(indexer.facts.directives.map(\.module))).sorted(), elixir: indexer.facts
        )
    }

    let list: ElixirTokens
    let path: String
    let language: LanguageID
    let readsBodies: Bool
    /// Every reader that can call itself checks this first.
    let stack = StackSpace()
    private let units: [UInt16]

    /// The module that is being read, and the function in it.
    var module = ""
    var function: String?
    /// The offset where names of the innermost block stop being visible.
    var blockEnd: Int
    /// The full name of each module that has a short one here.
    var aliases: [String: String] = [:]
    /// The function whose `quote` is being read.
    var quotedIn: String?
    /// The names that the patterns of one function head, clause or match have bound so far. A name that comes again there
    /// means the same value.
    var boundNames: Set<String> = []
    /// Whether a schema's fields are being read.
    var isInSchema = false
    /// The documentation that belongs to the next declaration.
    var documentation: String?
    /// The functions of each module so far, by name and arity. The clauses of one are a single declaration.
    var knownFunctions: Set<String> = []
    var declarations: [SymbolDeclaration] = []
    var references: [SymbolReference] = []
    var facts = ElixirFileFacts()

    private init(tokens: [ElixirToken], source: String, path: String, language: LanguageID, readsBodies: Bool) {
        list = ElixirTokens(tokens.filter { $0.kind != .comment })
        units = Array(source.utf16)
        self.path = path
        self.language = language
        self.readsBodies = readsBodies
        blockEnd = units.count + 1
    }

    // MARK: - Recording

    var enclosingSymbol: String? { function ?? (module.isEmpty ? nil : module) }

    /// Source text on one line, for a signature.
    func sourceText(_ range: Range<Int>, limit: Int = 240) -> String {
        guard !range.isEmpty else { return "" }
        let end = list[range.upperBound - 1].range.end
        let text = String(decoding: units[list.offset(range.lowerBound)..<end], as: UTF16.self)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > limit ? "\(text.prefix(limit))…" : text
    }

    mutating func declare(
        _ name: String, qualifiedName: String? = nil, as kind: SymbolKind, at index: Int, signature: Range<Int>, conformances: [String] = [],
        modifiers: [String] = []
    ) {
        declarations.append(SymbolDeclaration(
            name: name, qualifiedName: qualifiedName, kind: kind, language: language, filePath: path, range: list[index].range,
            enclosingSymbol: module.isEmpty ? nil : module, signature: sourceText(signature), documentation: documentation,
            conformances: conformances, modifiers: quotedIn == nil ? modifiers : modifiers + [Self.quotedModifier]
        ))
        documentation = nil
    }

    /// Marks a function that `use` puts into another module.
    static let quotedModifier = "quoted"
    static let privateModifier = "private"
    static let callbackModifier = "callback"

    mutating func refer(
        to name: String, at range: SourceRange, as kind: ReferenceKind, qualifier: String? = nil, arity: Int? = nil
    ) {
        if let arity { facts.callArities[range.offset] = arity }
        references.append(SymbolReference(
            name: name, filePath: path, range: range, enclosingSymbol: enclosingSymbol, kind: kind, qualifier: qualifier
        ))
    }

    /// Records a module's name and returns the full one.
    @discardableResult
    mutating func referToModule(at index: Int, under prefix: String? = nil, as kind: ReferenceKind = .typeReference) -> String {
        let full = prefix.map { "\($0).\(list.text(index))" } ?? expand(list.text(index))
        refer(to: ElixirNames.lastPart(of: full), at: list[index].range, as: kind, qualifier: full)
        return full
    }

    /// The full name of a module, as far as this file says.
    func expand(_ name: String) -> String {
        if name == "__MODULE__" { return module }
        let first = name.prefix { $0 != "." }
        return aliases[String(first)].map { $0 + name.dropFirst(first.count) } ?? name
    }

    /// - Parameter start: Where the name can be used from. By default from where it stands.
    /// - Parameter end: Where the name stops being visible. By default at the end of the block.
    mutating func bind(_ index: Int, from start: Int? = nil, to end: Int? = nil, type: String? = nil) {
        guard readsBodies else { return }
        facts.bindings.append(ElixirFileFacts.Binding(
            name: list.text(index), range: list[index].range, visibleFrom: start ?? list.offset(index), visibleTo: end ?? blockEnd, type: type
        ))
    }

    // MARK: - Blocks

    /// Reads statements, or clauses when the block has arrows. What it binds and what it gives a short name to is its own.
    ///
    /// - Parameter matches: Whether the left side of an arrow is a pattern, as everywhere but in `cond`.
    mutating func readBlock(_ range: Range<Int>, matches: Bool = true) {
        guard !stack.isLow, !range.isEmpty else { return }
        let outer = (blockEnd, aliases)
        blockEnd = min(blockEnd, list.offset(range.upperBound))
        defer { (blockEnd, aliases) = outer }
        if let arrow = list.firstIndex(in: range, where: { list.isAt($0, "->") }) {
            readClauses(range, firstArrow: arrow, matches: matches)
        } else {
            for statement in list.statements(range) { readStatement(statement) }
        }
    }

    private mutating func readClauses(_ range: Range<Int>, firstArrow: Int, matches: Bool) {
        let end = blockEnd
        defer { blockEnd = end }
        var start = range.lowerBound
        var arrow = firstArrow
        while true {
            let next = list.firstIndex(in: arrow + 1..<range.upperBound) { list.isAt($0, "->") }
            // The next clause starts on the last line before its arrow.
            var bodyEnd = next ?? range.upperBound
            if let next {
                while bodyEnd > arrow + 1, !isLineEnd(bodyEnd - 1, before: next) { bodyEnd -= 1 }
            }
            blockEnd = min(end, list.offset(bodyEnd))
            let guardIndex = list.firstIndex(in: start..<arrow) { list.isAt($0, "when") } ?? arrow
            boundNames = []
            for part in list.arguments(start..<guardIndex) {
                if matches { readPattern(part) } else { readExpression(part) }
            }
            readExpression(min(guardIndex + 1, arrow)..<arrow)
            readBlock(arrow + 1..<max(arrow + 1, bodyEnd))
            guard let next else { return }
            (start, arrow) = (bodyEnd, next)
        }
    }

    /// Whether the token ends a line outside everything that is still open at `limit`.
    private func isLineEnd(_ index: Int, before limit: Int) -> Bool {
        guard list.isLineEnd(index) else { return false }
        return list.firstIndex(in: index..<limit + 1) { $0 == limit } != nil
    }

    mutating func readStatement(_ range: Range<Int>) {
        let first = list[range.lowerBound]
        if first.kind == .attribute, language == .elixir, readAttribute(range) { return }
        if first.kind == .identifier, range.count > 1, !list.isAt(range.lowerBound + 1, "=") {
            if ElixirNames.definitions.contains(first.text), readDefinition(range) { return }
            if ElixirNames.directives.contains(first.text), readDirective(range) { return }
        }
        readExpression(range)
    }

    // MARK: - Module attributes

    /// Reads `@name value`. Returns `false` when the attribute is only read.
    private mutating func readAttribute(_ range: Range<Int>) -> Bool {
        let index = range.lowerBound
        let name = String(list.text(index).dropFirst())
        let value = index + 1..<range.upperBound
        guard !value.isEmpty, list[value.lowerBound].hasSpaceBefore, startsArgument(value.lowerBound) else { return false }
        switch name {
        case "doc", "typedoc":
            if list.kind(value.lowerBound) == .string { documentation = list[value.lowerBound].documentation }
        case "moduledoc", "shortdoc":
            break
        case "spec", "callback", "macrocallback":
            readSpecification(value, isCallback: name != "spec")
        case "type", "typep", "opaque":
            readTypeDeclaration(value, signature: range, isPrivate: name == "typep")
        default:
            readExpression(value)
            guard !ElixirNames.reservedAttributes.contains(name), quotedIn == nil else { break }
            declare("@\(name)", as: .property, at: index, signature: range)
        }
        return true
    }
}
