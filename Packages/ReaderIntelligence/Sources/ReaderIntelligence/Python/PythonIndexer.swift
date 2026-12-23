import Foundation

/// Token-driven Python declaration, reference, docstring and import indexer. It reads source as text and
/// never imports, evaluates or runs anything in it.
///
/// Scopes come from the logical-line indentation reported by `PythonLexer`. Declarations are the names a
/// reader can navigate to: classes, functions, methods, and module-, class- and instance-level
/// variables. Parameters, loop targets, comprehension variables and other local names are recorded as
/// bindings in `PythonFileFacts`, so resolution can follow a local name without flooding symbol search.
struct PythonIndexer {
    /// `SymbolReference.qualifier` for a member access whose receiver is not a plain name chain,
    /// such as `make().value`. The resolver must not guess the receiver's type.
    static let unknownReceiver = "?"

    static func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        var indexer = PythonIndexer(source: source, path: path)
        indexer.run()
        return indexer.snapshot(contentHash: contentHash)
    }

    enum ScopeKind { case module, `class`, function }

    struct Scope {
        let kind: ScopeKind
        /// Dotted from the top of the module, and empty for the module itself.
        let qualifiedName: String
        let headerIndent: Int
        /// The name of the first parameter of a method, which stands for the instance or class.
        var receiver: String?
        var isEnum = false
        /// Names a `global` statement binds in the module instead of here.
        var globals: Set<String> = []
    }

    /// A declaration whose documentation may still follow on the next line.
    struct PendingDeclaration {
        let name: String
        let qualifiedName: String
        let kind: SymbolKind
        let range: SourceRange
        let enclosingSymbol: String?
        var signature: String?
        var documentation: String?
        var conformances: [String] = []
        var modifiers: [String] = []
    }

    struct LogicalLine {
        let tokens: [PythonToken]
        let indent: Int
    }

    struct Decorator {
        let text: String
        /// The dotted name without call arguments, such as `app.route`.
        let name: String
    }

    let path: String
    private let units: [UInt16]
    private let lines: [LogicalLine]

    var scopes = [Scope(kind: .module, qualifiedName: "", headerIndent: -1)]
    var declarations: [PendingDeclaration] = []
    var references: [SymbolReference] = []
    var imports: [PythonImport] = []
    var bindings: [PythonBinding] = []
    var valueHints: [PythonValueHint] = []
    var callSites: [PythonCallSite] = []
    var stringConstants: [PythonStringConstant] = []
    var topLevelImports: [String] = []
    /// The names in `__all__`, once the module assigns it.
    var exportedNames: [String]?
    /// Scope and name of each variable declared so far. A later assignment is a reference.
    var declaredNames: Set<String> = []
    var instanceAttributes: [PendingDeclaration] = []
    /// Decorators read so far, and the calls among them, which belong to the next definition.
    var decorators: [Decorator] = []
    var decoratorCallSites: [Int] = []
    /// The indent of the line being read. A definition's scope lasts until a line that is indented no further.
    var lineIndent = 0
    /// The definition whose docstring the next line may be.
    var awaitingDocstring: (declaration: Int, headerIndent: Int)?
    private var moduleDocumentation: String?

    private init(source: String, path: String) {
        self.path = path
        units = Array(source.utf16)
        lines = Self.logicalLines(PythonLexer.tokenize(source))
    }

    private static func logicalLines(_ tokens: [PythonToken]) -> [LogicalLine] {
        tokens.split { $0.kind == .newline }.compactMap { line in
            let tokens = line.filter { $0.kind != .comment }
            guard let first = tokens.first else { return nil }
            return LogicalLine(tokens: tokens, indent: first.indent)
        }
    }

    // MARK: - Reading

    private mutating func run() {
        for (index, line) in lines.enumerated() {
            while scopes.count > 1, scope.headerIndent >= line.indent { scopes.removeLast() }
            lineIndent = line.indent
            readDocstring(line, isFirstLine: index == 0)
            for statement in line.tokens.statements { readStatement(statement) }
        }
    }

    private func snapshot(contentHash: String) -> FileIndexSnapshot {
        // The class body's own declaration of a name wins over `self.name = ...` in a method.
        let declared = Set(declarations.map(\.qualifiedName))
        let all = declarations + instanceAttributes.filter { !declared.contains($0.qualifiedName) }
        return FileIndexSnapshot(
            filePath: path, language: .python, contentHash: contentHash,
            declarations: all.sorted { $0.range.offset < $1.range.offset }.map { pending in
                SymbolDeclaration(
                    name: pending.name, qualifiedName: pending.qualifiedName, kind: pending.kind, language: .python,
                    filePath: path, range: pending.range, enclosingSymbol: pending.enclosingSymbol,
                    signature: pending.signature, documentation: pending.documentation,
                    conformances: pending.conformances, modifiers: pending.modifiers
                )
            },
            references: references, imports: topLevelImports,
            python: PythonFileFacts(
                imports: imports, bindings: bindings, allNames: exportedNames, moduleDocumentation: moduleDocumentation,
                valueHints: valueHints, callSites: callSites, stringConstants: stringConstants
            )
        )
    }

    var scope: Scope { scopes[scopes.count - 1] }
    var enclosingSymbol: String? { scope.qualifiedName.isEmpty ? nil : scope.qualifiedName }

    func qualify(_ name: String) -> String {
        enclosingSymbol.map { "\($0).\(name)" } ?? name
    }

    /// The source of a run of tokens on one line, without line continuations.
    func sourceText(of tokens: [PythonToken], limit: Int = 200) -> String {
        guard let first = tokens.first?.range, let last = tokens.last?.range else { return "" }
        let source = String(decoding: units[first.offset..<last.offset + last.length], as: UTF16.self)
        let line = source.split { " \n\t\r\\".contains($0) }.joined(separator: " ")
        return line.count > limit ? "\(line.prefix(limit))…" : line
    }

    // MARK: - Docstrings

    private mutating func readDocstring(_ line: LogicalLine, isFirstLine: Bool) {
        defer { awaitingDocstring = nil }
        guard let text = line.tokens.stringValue else { return }
        if let awaiting = awaitingDocstring, line.indent > awaiting.headerIndent {
            declarations[awaiting.declaration].documentation = Self.cleaned(text)
        } else if isFirstLine {
            moduleDocumentation = Self.cleaned(text)
        }
    }

    /// Mirrors `inspect.cleandoc`: drops the first line's indent and the common indent of the rest.
    static func cleaned(_ docstring: String) -> String {
        func indent(of line: String) -> Int { line.prefix { $0 == " " || $0 == "\t" }.count }
        func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

        let lines = docstring.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let margin = lines.dropFirst().filter { !isBlank($0) }.map(indent).min() ?? 0
        let cleaned = [lines[0].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))]
            + lines.dropFirst().map { String($0.dropFirst(min(margin, indent(of: $0)))) }
        guard let first = cleaned.firstIndex(where: { !isBlank($0) }),
              let last = cleaned.lastIndex(where: { !isBlank($0) }) else { return "" }
        return cleaned[first...last].joined(separator: "\n")
    }

    // MARK: - Statements

    mutating func readStatement(_ statement: [PythonToken]) {
        guard let first = statement.first else { return }
        if first.isPunctuation("@") {
            readDecorator(Array(statement.dropFirst()))
            return
        }
        let isAsync = first.isKeyword("async") && statement.count > 1
        let tokens = isAsync ? Array(statement.dropFirst()) : statement
        let header = Array(tokens.dropFirst())
        switch tokens[0].text {
        case "def" where tokens[0].kind == .keyword: readFunction(tokens, isAsync: isAsync)
        case "class" where tokens[0].kind == .keyword: readClass(tokens)
        case _ where tokens[0].kind == .keyword: readKeywordStatement(tokens)
        case _ where tokens[0].kind == .controlKeyword: readCompoundStatement(tokens[0].text, header)
        default: readAssignment(tokens)
        }
        decorators = []
        decoratorCallSites = []
    }

    private mutating func readDecorator(_ expression: [PythonToken]) {
        decorators.append(Decorator(text: "@" + sourceText(of: expression, limit: 160), name: expression.dottedName))
        let firstNewSite = callSites.count
        readExpression(expression)
        // Only the decorator's own call decorates the next definition, not calls nested in its arguments. It is
        // the call whose closing parenthesis ends the expression.
        guard let last = expression.indices.last, expression[last].isPunctuation(")"),
              let open = expression.indices.first(where: {
                  expression[$0].isPunctuation("(") && expression.matchingClose(from: $0) == last
              }), open > 0 else { return }
        let callee = expression[open - 1].range
        if let site = callSites.indices[firstNewSite...].first(where: { callSites[$0].calleeRange == callee }) {
            decoratorCallSites.append(site)
        }
    }

    private mutating func readKeywordStatement(_ tokens: [PythonToken]) {
        switch tokens[0].text {
        case "import": readImport(tokens)
        case "from": readFromImport(tokens)
        case "type": readTypeAlias(tokens)
        case "global":
            for name in tokens.dropFirst() where name.kind == .identifier {
                scopes[scopes.count - 1].globals.insert(name.text)
            }
        case "nonlocal": break
        default: readAssignment(tokens)
        }
    }

    /// Reads the part before the colon according to its keyword, and then a body on the same line.
    private mutating func readCompoundStatement(_ keyword: String, _ rest: [PythonToken]) {
        let isCompound = [
            "for", "with", "except", "case", "if", "elif", "while", "match", "else", "try", "finally",
        ].contains(keyword)
        guard isCompound else {
            readExpression(rest)
            return
        }
        let colon = rest.firstTopLevel { $0.isPunctuation(":") } ?? rest.count
        let header = Array(rest[..<colon])
        switch keyword {
        case "for": readForHeader(header)
        case "with": readTargets(in: header, as: .withTarget)
        case "except":
            let isGroup = header.first?.isPunctuation("*") == true
            readTargets(in: isGroup ? Array(header.dropFirst()) : header, as: .exceptTarget)
        case "case": readPattern(header)
        default: readExpression(header)
        }
        readStatement(Array(rest.dropFirst(colon + 1)))
    }
}
