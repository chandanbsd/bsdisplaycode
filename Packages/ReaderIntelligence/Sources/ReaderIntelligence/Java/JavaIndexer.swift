import Foundation

/// Records the declarations, scoped references, annotations and framework calls in one Java file.
///
/// Scopes come from matching brackets. A name is a declaration when it follows `class` or a similar word, or
/// when a type comes right before it and the next token is one that ends a method, field or variable name.
struct JavaIndexer {
    static func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        let tokens = JavaLexer.tokenize(source).filter { $0.kind != .comment || $0.isDocumentation }
        var indexer = JavaIndexer(tokens: tokens, path: path, sourceLength: source.utf16.count)
        while indexer.position < tokens.count {
            indexer.leaveFinishedScopes()
            indexer.readToken()
            indexer.position += 1
        }
        return FileIndexSnapshot(
            filePath: path, language: .java, contentHash: contentHash, declarations: indexer.declarations,
            references: indexer.references, imports: indexer.imports, frameworkCalls: indexer.frameworkCalls,
            java: indexer.facts
        )
    }

    /// A type or method whose body holds the current token. `end` is a token index.
    private struct Scope {
        let declaration: SymbolDeclaration
        let end: Int
    }

    /// What was read since the last statement or body ended, all of which describes the next declaration.
    private struct Pending {
        var documentation: String?
        var modifiers: [String] = []
        var annotations: [String: String] = [:]
    }

    private static let typeIntroducers: [String: SymbolKind] = [
        "class": .class, "interface": .protocol, "enum": .enum, "record": .struct,
    ]
    private static let modifiers: Set<String> = ["abstract", "final", "private", "protected", "public", "static"]
    /// Tokens other than a type's name that can end a written type.
    private static let typeEndings: Set<String> = [
        ">", "]", "void", "int", "double", "float", "long", "short", "boolean", "byte", "char", "var",
    ]

    private let tokens: [JavaToken]
    private let path: String
    private let sourceLength: Int
    /// The token index of each bracket's partner, in both directions.
    private let partners: [Int: Int]
    private var position = 0

    private var declarations: [SymbolDeclaration] = []
    private var references: [SymbolReference] = []
    private var imports: [String] = []
    private var frameworkCalls: [FrameworkCallSite] = []
    private var facts = JavaFileFacts()

    private var scopes: [Scope] = []
    /// Token indexes at which the open blocks end.
    private var blockEnds: [Int] = []
    private var pending = Pending()
    /// Whether the current statement is past its `=`, where names are read and not declared.
    private var isAfterAssignment = false

    private init(tokens: [JavaToken], path: String, sourceLength: Int) {
        self.tokens = tokens
        self.path = path
        self.sourceLength = sourceLength
        partners = Self.matchBrackets(tokens)
    }

    private static func matchBrackets(_ tokens: [JavaToken]) -> [Int: Int] {
        var partners: [Int: Int] = [:]
        var open: [Int] = []
        for (index, token) in tokens.enumerated() {
            switch token.text {
            case "(", "{":
                open.append(index)
            case ")", "}":
                guard let start = open.popLast() else { continue }
                partners[start] = index
                partners[index] = start
            default:
                break
            }
        }
        return partners
    }

    /// The text of the token at `index`, or an empty string outside the file.
    private func text(at index: Int) -> String {
        tokens.indices.contains(index) ? tokens[index].text : ""
    }

    private func joinedText(_ range: Range<Int>, separator: String = "") -> String {
        tokens[range].map(\.text).joined(separator: separator)
    }

    /// The first token at or after `start` with one of these texts, or the end of the file.
    private func index(ofAny texts: Set<String>, from start: Int) -> Int {
        tokens[min(start, tokens.count)...].firstIndex { texts.contains($0.text) } ?? tokens.count
    }

    // MARK: - Statements

    private mutating func leaveFinishedScopes() {
        while let scope = scopes.last, scope.end <= position { scopes.removeLast() }
        while let end = blockEnds.last, end <= position { blockEnds.removeLast() }
    }

    private mutating func readToken() {
        let token = tokens[position]
        switch token.text {
        case _ where token.kind == .comment:
            pending.documentation = token.text.dropFirst(3).dropLast(2).trimmingCharacters(in: .whitespacesAndNewlines)
        case "package":
            let end = index(ofAny: [";"], from: position + 1)
            facts.package = joinedText(position + 1..<end)
            position = end
        case "import":
            readImport()
        case "@" where position + 1 < tokens.count && text(at: position + 1) != "interface":
            readAnnotation()
        case "{", "}", ";":
            if token.text == "{" { blockEnds.append(partners[position] ?? tokens.count) }
            pending = Pending()
            isAfterAssignment = false
        case "=":
            isAfterAssignment = true
        case _ where Self.modifiers.contains(token.text):
            pending.modifiers.append(token.text)
        case _ where token.kind == .identifier:
            if let declaration = declaration(of: token) {
                declare(declaration, at: token)
            } else {
                readReference(token)
            }
        default:
            break
        }
    }

    private mutating func readImport() {
        let start = text(at: position + 1) == "static" ? position + 2 : position + 1
        let end = index(ofAny: [";"], from: start)
        defer { position = end }
        guard start < end else { return }
        let name = joinedText(start..<end)
        imports.append(name)
        let last = tokens[end - 1]
        guard last.text != "*" else { return }
        references.append(SymbolReference(
            name: last.text, filePath: path, range: last.range, kind: .importModule,
            qualifier: name.split(separator: ".").dropLast().joined(separator: ".")
        ))
    }

    private mutating func readAnnotation() {
        var nameIndex = position + 1
        while text(at: nameIndex + 1) == ".", nameIndex + 2 < tokens.count { nameIndex += 2 }
        let hasArguments = text(at: nameIndex + 1) == "("
        let end = hasArguments ? partners[nameIndex + 1] ?? nameIndex : nameIndex
        pending.annotations[text(at: nameIndex)] = end > nameIndex ? joinedText(nameIndex + 2..<end) : ""
        references.append(SymbolReference(
            name: text(at: nameIndex), filePath: path, range: tokens[nameIndex].range,
            enclosingSymbol: scopes.last?.declaration.qualifiedName, kind: .typeReference
        ))
        position = end
    }

    // MARK: - Declarations

    private struct Declaration {
        let kind: SymbolKind
        /// The token index at which the declaration's scope ends.
        let end: Int
        var signature: String?
        var conformances: [String] = []
        var type: String?
        var arity: Int?
    }

    private func declaration(of token: JavaToken) -> Declaration? {
        let previous = text(at: position - 1)
        let next = text(at: position + 1)
        if let kind = Self.typeIntroducers[previous] { return typeDeclaration(kind) }
        guard let owner = scopes.last?.declaration else { return nil }

        let isInMethod = owner.kind == .method || owner.kind == .initializer
        let followsType = position > 0 && (tokens[position - 1].kind == .identifier || Self.typeEndings.contains(previous))
        let isConstructor = owner.name == token.text
        if next == "(", !isInMethod, !isAfterAssignment, previous != ".", previous != "new",
           followsType || isConstructor, let close = partners[position + 1] {
            return methodDeclaration(isConstructor ? .initializer : .method, closeIndex: close)
        }
        if followsType, ["=", ";", ",", ")"].contains(next), !isAfterAssignment || next == "=" {
            return variableDeclaration(isLocal: isInMethod)
        }
        return nil
    }

    private func typeDeclaration(_ kind: SymbolKind) -> Declaration {
        let body = index(ofAny: ["{", ";"], from: position + 1)
        var conformances: [String] = []
        var angleDepth = 0
        var isListingBases = false
        for index in position + 1..<max(body, position + 1) {
            let word = text(at: index)
            if word == "<" { angleDepth += 1 }
            if word == ">" { angleDepth -= 1 }
            guard angleDepth == 0 else { continue }
            if word == "extends" || word == "implements" {
                isListingBases = true
            } else if word == "permits" {
                isListingBases = false
            } else if isListingBases, tokens[index].kind == .identifier, text(at: index + 1) != "." {
                conformances.append(word)
            }
        }
        return Declaration(kind: kind, end: partners[body] ?? tokens.count, conformances: conformances)
    }

    private func methodDeclaration(_ kind: SymbolKind, closeIndex: Int) -> Declaration {
        var body = closeIndex + 1
        if text(at: body) == "throws" { body = index(ofAny: ["{", ";"], from: body) }
        return Declaration(
            kind: kind, end: partners[body] ?? body,
            signature: joinedText(position..<closeIndex + 1, separator: " "),
            type: text(at: position - 1), arity: arity(openIndex: position + 1)
        )
    }

    private func variableDeclaration(isLocal: Bool) -> Declaration {
        let blockEnd = blockEnds.last ?? tokens.count
        let end = isLocal ? min(blockEnd, scopes.last?.end ?? blockEnd) : blockEnd
        return Declaration(kind: isLocal ? .variable : .property, end: end, type: writtenType())
    }

    /// The type before the name at `position`: `Order` for `List<Order>` in a collection association, whose
    /// element is what the relationship leads to, and `List` for any other generic type.
    private func writtenType() -> String {
        var index = position - 1
        guard text(at: index) == ">" else { return text(at: index) }
        if pending.annotations["OneToMany"] != nil || pending.annotations["ManyToMany"] != nil {
            return text(at: index - 1)
        }
        var angleDepth = 1
        while index > 0, angleDepth > 0 {
            index -= 1
            if text(at: index) == ">" { angleDepth += 1 }
            if text(at: index) == "<" { angleDepth -= 1 }
        }
        return text(at: index - 1)
    }

    private mutating func declare(_ found: Declaration, at name: JavaToken) {
        let owner = scopes.last?.declaration.qualifiedName
        let prefix = owner ?? facts.package
        // Overloads differ by their parameters, so a method's qualified name carries its signature.
        let localName = found.signature ?? name.text
        let declaration = SymbolDeclaration(
            name: name.text, qualifiedName: prefix.isEmpty ? localName : "\(prefix).\(localName)", kind: found.kind,
            language: .java, filePath: path, range: name.range, enclosingSymbol: owner, signature: localName,
            documentation: pending.documentation, conformances: found.conformances, modifiers: pending.modifiers
        )
        declarations.append(declaration)

        let offset = name.range.offset
        facts.scopeEnds[offset] = found.end < tokens.count ? tokens[found.end].range.offset : sourceLength
        facts.types[offset] = found.type
        facts.arity[offset] = found.arity
        if !pending.annotations.isEmpty { facts.annotations[offset] = pending.annotations }
        pending = Pending()
        if found.kind != .property, found.kind != .variable {
            scopes.append(Scope(declaration: declaration, end: found.end))
        }
    }

    // MARK: - References

    private mutating func readReference(_ token: JavaToken) {
        let isCall = text(at: position + 1) == "("
        if isCall { recordCall(token) }
        references.append(SymbolReference(
            name: token.text, filePath: path, range: token.range,
            enclosingSymbol: scopes.last?.declaration.qualifiedName, kind: isCall ? .call : .identifier,
            qualifier: text(at: position - 1) == "." ? text(at: position - 2) : nil
        ))
    }

    /// Records a call for the framework rules, both at its name and at a literal first argument, so either can
    /// be tapped.
    private mutating func recordCall(_ callee: JavaToken) {
        facts.arity[callee.range.offset] = arity(openIndex: position + 1)
        let argument = position + 2
        let isLiteral = text(at: argument).hasPrefix("\"") && [",", ")"].contains(text(at: argument + 1))
        let literal = isLiteral ? String(text(at: argument).dropFirst().dropLast()) : nil
        frameworkCalls.append(FrameworkCallSite(
            callName: callee.text, literalValue: literal, range: callee.range, filePath: path
        ))
        guard isLiteral else { return }
        frameworkCalls.append(FrameworkCallSite(
            callName: callee.text, literalValue: literal, range: tokens[argument].range, filePath: path
        ))
        references.append(SymbolReference(
            name: callee.text, filePath: path, range: tokens[argument].range, kind: .resourceLiteral
        ))
    }

    /// The number of comma-separated items inside a parenthesis, or `nil` when it is never closed.
    private func arity(openIndex: Int) -> Int? {
        guard let close = partners[openIndex], close > openIndex else { return nil }
        guard close > openIndex + 1 else { return 0 }
        var commas = 0
        var index = openIndex + 1
        while index < close {
            if text(at: index) == "," { commas += 1 }
            // Skip nested brackets, whose commas belong to another call.
            index = max(index, partners[index] ?? index) + 1
        }
        return commas + 1
    }
}
