import Foundation

/// Records the declarations, references and facts in one Rust file. It reads source as text: macros are not
/// expanded, build scripts do not run, and every `#[cfg]` branch is kept.
struct RustIndexer {
    /// `SymbolReference.qualifier` for a member whose receiver has no expression the resolver can follow.
    static let unknownReceiver = "?."

    /// - Parameter readsBodies: Whether to read what is inside functions. A library is only asked for what others can
    ///   name, and leaving bodies out makes that much faster.
    static func index(
        source: String, path: String, contentHash: String, readsBodies: Bool = true
    ) -> FileIndexSnapshot {
        var indexer = RustIndexer(source: source, path: path, readsBodies: readsBodies)
        indexer.readItems(indexer.list.indices)
        return FileIndexSnapshot(
            filePath: path, language: .rust, contentHash: contentHash, declarations: indexer.declarations,
            references: readsBodies ? indexer.references : [], imports: indexer.imports, rust: indexer.facts
        )
    }

    /// The item whose contents are being read.
    struct Scope {
        enum Kind {
            case module
            case type
            case implementation
            case trait
            case function
        }

        let kind: Kind
        /// Qualified name, and empty for the file itself.
        let name: String
        /// The token index where names declared in the innermost block stop being visible.
        var blockEnd: Int
    }

    /// What stands before an item and describes it.
    struct Prefix {
        var documentation: [String] = []
        var modifiers: [String] = []
        var derives: [String] = []
        /// The file that `#[path = "..."]` names.
        var modulePath: String?
        /// The files that `#[cfg_attr(windows, path = "...")]` names for some builds.
        var conditionalModulePaths: [String] = []
        /// The call sites of its attributes, which decorate the item.
        var callSites: [Int] = []

        var isPublic: Bool { modifiers.contains("pub") }
    }

    let list: TokenList
    let path: String
    let readsBodies: Bool
    /// Every reader that can call itself checks this first.
    let stack = StackSpace()
    private let units: [UInt16]
    private let documentation: [Int: String]

    var scope: Scope
    var declarations: [SymbolDeclaration] = []
    var references: [SymbolReference] = []
    var facts = RustFileFacts()
    /// The first name of every path that is imported, which is a crate or a module.
    private(set) var imports: [String] = []
    /// The callee offsets of the calls in `facts.callSites`, which later calls can be chained on.
    var recordedCalls: Set<Int> = []
    /// What the parameter of a closure that is about to be read stands for, by its position.
    var closureValues: [Int: String] = [:]

    private init(source: String, path: String, readsBodies: Bool) {
        self.path = path
        self.readsBodies = readsBodies
        units = Array(source.utf16)
        let (code, documentation) = CodeToken.separateDocumentation(
            RustLexer.tokenize(source), cleaned: Self.cleanedDocumentation
        )
        list = TokenList(code)
        self.documentation = documentation
        scope = Scope(kind: .module, name: "", blockEnd: code.count)
    }

    private static func cleanedDocumentation(_ comment: String) -> String {
        if comment.hasPrefix("///") {
            let text = comment.dropFirst(3)
            return String(text.first == " " ? text.dropFirst() : text)
        }
        let lines = comment.dropFirst(3).dropLast(comment.hasSuffix("*/") ? 2 : 0).components(separatedBy: "\n")
        return lines.map { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            return text.hasPrefix("*") ? String(text.dropFirst()).trimmingCharacters(in: .whitespaces) : text
        }
        .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Recording

    var enclosingSymbol: String? { scope.name.isEmpty ? nil : scope.name }

    func qualify(_ name: String) -> String { scope.name.isEmpty ? name : "\(scope.name)::\(name)" }

    /// Reads with another scope, and returns to this one.
    mutating func reading(_ kind: Scope.Kind, named name: String, to end: Int, _ body: (inout RustIndexer) -> Void) {
        let outer = scope
        scope = Scope(kind: kind, name: name, blockEnd: end)
        body(&self)
        scope = outer
    }

    /// Source text on one line, without what a signature does not need.
    func sourceText(_ range: Range<Int>, limit: Int = 240) -> String {
        guard !range.isEmpty else { return "" }
        let span = list.range(range)
        let text = String(decoding: units[span.offset..<span.end], as: UTF16.self)
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > limit ? "\(text.prefix(limit))…" : text
    }

    @discardableResult
    mutating func declare(
        _ index: Int, as kind: SymbolKind, name: String? = nil, _ prefix: Prefix, signature: Range<Int>? = nil,
        conformances: [String] = []
    ) -> SymbolDeclaration {
        let name = name ?? list.text(index)
        let documentation = prefix.documentation.joined(separator: "\n")
        let declaration = SymbolDeclaration(
            name: name, qualifiedName: qualify(name), kind: kind, language: .rust, filePath: path,
            range: list[index].range, enclosingSymbol: enclosingSymbol,
            signature: signature.map { sourceText($0) }, documentation: documentation.isEmpty ? nil : documentation,
            conformances: conformances, modifiers: prefix.modifiers
        )
        declarations.append(declaration)
        for site in prefix.callSites { facts.callSites[site].decorates = declaration.qualifiedName }
        return declaration
    }

    mutating func refer(to index: Int, as kind: ReferenceKind, qualifier: String? = nil) {
        references.append(SymbolReference(
            name: list.text(index), filePath: path, range: list[index].range, enclosingSymbol: enclosingSymbol, kind: kind,
            qualifier: qualifier
        ))
    }

    mutating func bind(
        _ index: Int, as kind: RustFileFacts.Binding.Kind, visible: Range<Int>, type: String? = nil, value: String? = nil
    ) {
        guard list.text(index) != "_" else { return }
        facts.bindings.append(RustFileFacts.Binding(
            name: list.text(index), kind: kind, range: list[index].range, visibleFrom: visible.lowerBound,
            visibleTo: visible.upperBound, type: type?.isEmpty == true ? nil : type, value: value
        ))
    }

    mutating func recordImport(of crate: String) {
        if !["self", "super", "crate", ""].contains(crate), !imports.contains(crate) { imports.append(crate) }
    }

    /// The documentation written above the token at `index`.
    func documentation(at index: Int) -> String? { documentation[index] }
}
