import Foundation

/// Records the declarations, references, imports and framework calls in one Swift file.
///
/// Scopes come from matching braces. The indexer judges each name from its neighbouring tokens and leaves
/// resolving it to the index, which sees every file.
struct SwiftIndexer {
    static func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        var indexer = SwiftIndexer(tokens: SwiftLexer.tokenize(source), path: path)
        while indexer.position < indexer.tokens.count { indexer.readToken() }
        return FileIndexSnapshot(
            filePath: path, language: .swift, contentHash: contentHash, declarations: indexer.declarations,
            references: indexer.references, imports: indexer.imports.sorted(), frameworkCalls: indexer.frameworkCalls
        )
    }

    private struct Scope {
        let qualifiedName: String
        let braceDepth: Int
    }

    private static let modifiers: Set<String> = [
        "async", "borrowing", "consuming", "convenience", "dynamic", "fileprivate", "final", "indirect", "internal",
        "isolated", "lazy", "mutating", "nonisolated", "nonmutating", "open", "override", "package", "private",
        "public", "required", "sending", "static", "unowned", "weak",
    ]

    private static let maxSignatureTokens = 16

    private let tokens: [SwiftToken]
    private let path: String
    private var position = 0

    private var declarations: [SymbolDeclaration] = []
    private var references: [SymbolReference] = []
    private var imports: Set<String> = []
    private var frameworkCalls: [FrameworkCallSite] = []

    private var braceDepth = 0
    private var scopes: [Scope] = []
    /// The declaration whose body the next opening brace starts.
    private var pendingScope: String?
    /// Documentation and modifiers read so far, which belong to the next declaration.
    private var documentation: [String] = []
    private var modifiers: [String] = []

    private init(tokens: [SwiftToken], path: String) {
        self.tokens = tokens
        self.path = path
    }

    private var enclosingSymbol: String? { scopes.last?.qualifiedName }

    // MARK: - Tokens

    private mutating func readToken() {
        let token = tokens[position]
        switch token.kind {
        case .documentation:
            let text = Self.documentationText(token.text)
            if !text.isEmpty { documentation.append(text) }
        case .attribute:
            modifiers.append(token.text)
        case .punctuation:
            readBrace(token)
        case .keyword:
            readKeyword(token)
        case .macro:
            references.append(SymbolReference(
                name: String(token.text.dropFirst()), filePath: path, range: token.range,
                enclosingSymbol: enclosingSymbol, kind: .macroUse
            ))
        case .identifier:
            readReference(token)
        case .newline, .comment, .controlKeyword, .directive, .string, .number:
            break
        }
        position += 1
    }

    private mutating func readBrace(_ token: SwiftToken) {
        if token.text == "{" {
            braceDepth += 1
            if let name = pendingScope { scopes.append(Scope(qualifiedName: name, braceDepth: braceDepth)) }
            pendingScope = nil
        } else if token.text == "}" {
            if scopes.last?.braceDepth == braceDepth { scopes.removeLast() }
            braceDepth = max(0, braceDepth - 1)
            discardPending()
        }
    }

    private mutating func readKeyword(_ token: SwiftToken) {
        if Self.modifiers.contains(token.text) {
            modifiers.append(token.text)
        } else if token.text == "init" {
            let name = enclosingSymbol.map { "\($0).init" } ?? "init"
            declare("init", as: .initializer, at: token.range)
            pendingScope = name
        } else if token.text == "import" {
            readImport()
        } else if let kind = Self.declarationKind(introducedBy: token.text), let name = nextIndex(after: position),
                  tokens[name].kind == .identifier {
            readDeclaration(kind == .method && enclosingSymbol == nil ? .function : kind, nameIndex: name)
        }
    }

    /// `import Foundation`, or one symbol with its kind, as in `import struct Foundation.Date`.
    private mutating func readImport() {
        guard var index = nextIndex(after: position) else { return }
        if tokens[index].kind == .keyword, let next = nextIndex(after: index) { index = next }
        guard tokens[index].kind == .identifier else { return }
        let module = tokens[index]
        imports.insert(module.text)
        references.append(SymbolReference(
            name: module.text, filePath: path, range: module.range, enclosingSymbol: enclosingSymbol, kind: .importModule
        ))
        position = index
    }

    private mutating func readDeclaration(_ kind: SymbolKind, nameIndex: Int) {
        let name = tokens[nameIndex].name
        let isTypeLike = kind.isType || kind == .extension
        let qualifiedName = enclosingSymbol.map { "\($0).\(name)" } ?? name
        declare(name, as: kind, at: tokens[nameIndex].range, conformances: isTypeLike ? conformances(after: nameIndex) : [])
        if isTypeLike || kind == .method || kind == .function { pendingScope = qualifiedName }
        // Conformances are read again as ordinary references, so each keeps its own location.
        position = nameIndex
    }

    private mutating func declare(
        _ name: String, as kind: SymbolKind, at range: SourceRange, conformances: [String] = []
    ) {
        declarations.append(SymbolDeclaration(
            name: name, kind: kind, language: .swift, filePath: path, range: range, enclosingSymbol: enclosingSymbol,
            signature: signature(from: position),
            documentation: documentation.isEmpty ? nil : documentation.joined(separator: "\n"),
            conformances: conformances, modifiers: modifiers
        ))
        discardPending()
    }

    private mutating func discardPending() {
        documentation.removeAll()
        modifiers.removeAll()
    }

    // MARK: - References

    private mutating func readReference(_ token: SwiftToken) {
        let isMember = position >= 2 && tokens[position - 1].isPunctuation(".") && tokens[position - 2].kind == .identifier
        let qualifier = isMember ? tokens[position - 2].name : nil
        let isCall = nextIndex(after: position).map { tokens[$0].isPunctuation("(") } ?? false
        if isCall { recordFrameworkCall(token) }

        let kind: ReferenceKind = if isCall { .call }
            else if qualifier != nil { .memberAccess }
            else if token.name.first?.isUppercase == true { .typeReference }
            else { .identifier }
        references.append(SymbolReference(
            name: token.name, filePath: path, range: token.range, enclosingSymbol: enclosingSymbol, kind: kind,
            qualifier: qualifier
        ))
        discardPending()
    }

    private mutating func recordFrameworkCall(_ callee: SwiftToken) {
        guard let open = nextIndex(after: position), let first = nextIndex(after: open) else { return }
        var label: String?
        var value = first
        if tokens[first].kind == .identifier, let colon = nextIndex(after: first), tokens[colon].isPunctuation(":"),
           let labelled = nextIndex(after: colon) {
            label = tokens[first].text
            value = labelled
        }
        // Only a plain literal that is the whole argument names something a rule can follow.
        var literal: String?
        if tokens[value].kind == .string, let end = nextIndex(after: value),
           tokens[end].isPunctuation(")") || tokens[end].isPunctuation(",") {
            literal = Self.plainStringContents(tokens[value].text)
        }
        frameworkCalls.append(FrameworkCallSite(
            callName: callee.text, argumentLabel: label, literalValue: literal, range: callee.range, filePath: path
        ))
    }

    // MARK: - Looking ahead

    private func nextIndex(after index: Int) -> Int? {
        tokens[(index + 1)...].firstIndex { $0.kind != .newline }
    }

    /// The types listed after the colon of a type declaration, as written.
    private func conformances(after nameIndex: Int) -> [String] {
        var index = nameIndex + 1
        var angleDepth = 0
        // The colon of a generic parameter, as in `struct Box<T: P>`, is not the one that lists conformances.
        while index < tokens.count {
            let token = tokens[index]
            if token.isPunctuation("{") { return [] }
            if token.isPunctuation(":"), angleDepth == 0 { break }
            angleDepth += Self.angleDepthChange(token, at: angleDepth)
            index += 1
        }

        var names: [String] = []
        var current = ""
        func finishName() {
            if !current.isEmpty { names.append(current) }
            current = ""
        }
        for token in tokens.dropFirst(index + 1) where token.kind != .newline {
            if token.isPunctuation("{") || token.isPunctuation("=") || token.text == "where" { break }
            angleDepth += Self.angleDepthChange(token, at: angleDepth)
            if token.isPunctuation(","), angleDepth == 0 {
                finishName()
            } else {
                current += token.text
            }
        }
        finishName()
        return names
    }

    private static func angleDepthChange(_ token: SwiftToken, at depth: Int) -> Int {
        if token.isPunctuation("<") { return 1 }
        return token.isPunctuation(">") && depth > 0 ? -1 : 0
    }

    /// The first line of a declaration, up to its body.
    private func signature(from start: Int) -> String {
        tokens[start...].prefix { $0.kind != .newline && !$0.isPunctuation("{") }
            .prefix(Self.maxSignatureTokens).map(\.text).joined(separator: " ")
    }

    // MARK: - Text

    private static func declarationKind(introducedBy keyword: String) -> SymbolKind? {
        switch keyword {
        case "class": .class
        case "struct": .struct
        case "enum": .enum
        case "protocol": .protocol
        case "actor": .actor
        case "extension": .extension
        case "func": .method
        case "let", "var": .property
        case "typealias": .typeAlias
        case "macro": .macro
        default: nil
        }
    }

    private static func documentationText(_ comment: String) -> String {
        if comment.hasPrefix("///") { return comment.dropFirst(3).trimmingCharacters(in: .whitespaces) }
        let body = comment.dropFirst(3)
        return (body.hasSuffix("*/") ? body.dropLast(2) : body).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func plainStringContents(_ literal: String) -> String? {
        guard literal.hasPrefix("\""), literal.hasSuffix("\""), literal.count >= 2, !literal.contains("\\(") else {
            return nil
        }
        return String(literal.dropFirst().dropLast())
    }
}
