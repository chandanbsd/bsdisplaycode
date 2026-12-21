import Foundation

/// Captures a literal framework or resource call discovered in source code.
public struct FrameworkCallSite: Hashable, Codable, Sendable {
    public let callName: String
    public let argumentLabel: String?
    /// `nil` when the argument is computed or interpolated rather than a plain string literal.
    public let literalValue: String?
    public let range: SourceRange
    public let filePath: String

    public init(
        callName: String,
        argumentLabel: String? = nil,
        literalValue: String?,
        range: SourceRange,
        filePath: String
    ) {
        self.callName = callName
        self.argumentLabel = argumentLabel
        self.literalValue = literalValue
        self.range = range
        self.filePath = filePath
    }
}

/// Token-driven Swift declaration, reference, doc-comment, and framework-call indexer.
public enum SwiftIndexer {
    private struct ScopeEntry {
        let name: String
        let qualifiedName: String
        let braceDepth: Int
    }

    private static let modifierKeywords: Set<String> = [
        "public", "private", "fileprivate", "internal", "open", "package",
        "static", "final", "override", "required", "convenience", "mutating",
        "nonmutating", "nonisolated", "isolated", "lazy", "weak", "unowned",
        "indirect", "dynamic", "async", "borrowing", "consuming", "sending",
    ]

    public static func index(source: String, path: String, contentHash: String) -> (FileIndexSnapshot, [FrameworkCallSite]) {
        let tokens = SwiftLexer.tokenize(source)
        var declarations: [SymbolDeclaration] = []
        var references: [SymbolReference] = []
        var imports: [String] = []
        var frameworkCalls: [FrameworkCallSite] = []

        var braceDepth = 0
        var scopeStack: [ScopeEntry] = []
        var pendingDocLines: [String] = []
        var pendingModifiers: [String] = []
        var pendingScope: (name: String, qualifiedName: String)?
        var lastDocLine = -10

        func currentEnclosing() -> String? {
            scopeStack.last?.qualifiedName
        }

        func consumeDoc() -> String? {
            guard !pendingDocLines.isEmpty else { return nil }
            let text = pendingDocLines.joined(separator: "\n")
            pendingDocLines.removeAll()
            return text
        }

        func consumeModifiers() -> [String] {
            let mods = pendingModifiers
            pendingModifiers.removeAll()
            return mods
        }

        func nextNonNewline(from start: Int) -> Int? {
            var cursor = start
            while cursor < tokens.count {
                if tokens[cursor].kind != .newline { return cursor }
                cursor += 1
            }
            return nil
        }

        func parseConformances(from start: Int) -> [String] {
            var cursor = start
            var parenDepth = 0
            var angleDepth = 0
            // Skip generic parameter list or function parameter list before `:`
            while cursor < tokens.count {
                let tok = tokens[cursor]
                if tok.kind == .punctuation && tok.text == "{" { return [] }
                if tok.kind == .punctuation && tok.text == "<" { angleDepth += 1 }
                else if tok.kind == .punctuation && tok.text == ">" && angleDepth > 0 { angleDepth -= 1 }
                else if tok.kind == .punctuation && tok.text == "(" { parenDepth += 1 }
                else if tok.kind == .punctuation && tok.text == ")" && parenDepth > 0 { parenDepth -= 1 }
                else if tok.kind == .punctuation && tok.text == ":" && parenDepth == 0 && angleDepth == 0 {
                    cursor += 1
                    break
                }
                cursor += 1
            }
            var conformances: [String] = []
            var current = ""
            angleDepth = 0
            while cursor < tokens.count {
                let tok = tokens[cursor]
                if tok.kind == .newline {
                    cursor += 1
                    continue
                }
                if tok.kind == .punctuation && (tok.text == "{" || tok.text == "=") { break }
                if tok.kind == .controlKeyword && tok.text == "where" { break }
                if tok.kind == .punctuation && tok.text == "<" { angleDepth += 1 }
                else if tok.kind == .punctuation && tok.text == ">" && angleDepth > 0 { angleDepth -= 1 }
                else if tok.kind == .punctuation && tok.text == "," && angleDepth == 0 {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { conformances.append(trimmed) }
                    current = ""
                    cursor += 1
                    continue
                }
                current += tok.text
                cursor += 1
            }
            let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { conformances.append(trimmed) }
            return conformances
        }

        func parseCallSite(nameToken: SwiftToken, afterIndex: Int) -> FrameworkCallSite? {
            guard let openIdx = nextNonNewline(from: afterIndex),
                  tokens[openIdx].kind == .punctuation, tokens[openIdx].text == "(" else {
                return nil
            }
            guard let argIdx = nextNonNewline(from: openIdx + 1) else { return nil }
            var label: String?
            var valueIdx = argIdx
            if tokens[argIdx].kind == .identifier,
               let colonIdx = nextNonNewline(from: argIdx + 1),
               tokens[colonIdx].kind == .punctuation, tokens[colonIdx].text == ":",
               let nextVal = nextNonNewline(from: colonIdx + 1) {
                label = tokens[argIdx].text
                valueIdx = nextVal
            }
            let valueTok = tokens[valueIdx]
            var literal: String?
            if valueTok.kind == .string {
                // Only plain uninterpolated string literals qualify as safe framework targets.
                let nextAfterString = nextNonNewline(from: valueIdx + 1)
                let endsCallOrArg = nextAfterString.map {
                    tokens[$0].kind == .punctuation && (tokens[$0].text == ")" || tokens[$0].text == ",")
                } ?? false
                if endsCallOrArg, let unwrapped = unwrapPlainStringLiteral(valueTok.text) {
                    literal = unwrapped
                }
            }
            let range = SourceRange(offset: nameToken.offset, length: nameToken.length, line: nameToken.line, column: nameToken.column)
            return FrameworkCallSite(
                callName: nameToken.text,
                argumentLabel: label,
                literalValue: literal,
                range: range,
                filePath: path
            )
        }

        var idx = 0
        while idx < tokens.count {
            let token = tokens[idx]

            switch token.kind {
            case .newline:
                if token.line - lastDocLine > 1 && !pendingDocLines.isEmpty {
                    // Blank line detaches doc comments only after a gap of >= 2 lines.
                }
                idx += 1
                continue

            case .docComment:
                let cleaned = cleanDocComment(token.text)
                if !cleaned.isEmpty { pendingDocLines.append(cleaned) }
                lastDocLine = token.line
                idx += 1
                continue

            case .comment:
                idx += 1
                continue

            case .attribute:
                pendingModifiers.append(token.text)
                idx += 1
                continue

            case .punctuation:
                if token.text == "{" {
                    braceDepth += 1
                    if let pending = pendingScope {
                        scopeStack.append(ScopeEntry(name: pending.name, qualifiedName: pending.qualifiedName, braceDepth: braceDepth))
                        pendingScope = nil
                    }
                } else if token.text == "}" {
                    if let top = scopeStack.last, top.braceDepth == braceDepth {
                        scopeStack.removeLast()
                    }
                    if braceDepth > 0 { braceDepth -= 1 }
                    pendingDocLines.removeAll()
                    pendingModifiers.removeAll()
                }
                idx += 1
                continue

            case .keyword:
                if token.text == "import" {
                    if let modIdx = nextNonNewline(from: idx + 1),
                       tokens[modIdx].kind == .identifier || tokens[modIdx].kind == .backtickIdentifier {
                        let moduleName = tokens[modIdx].text
                        imports.append(moduleName)
                        references.append(SymbolReference(
                            name: moduleName,
                            filePath: path,
                            range: SourceRange(offset: tokens[modIdx].offset, length: tokens[modIdx].length, line: tokens[modIdx].line, column: tokens[modIdx].column),
                            enclosingSymbol: currentEnclosing(),
                            kind: .importModule
                        ))
                        idx = modIdx + 1
                        continue
                    }
                }

                if modifierKeywords.contains(token.text) {
                    pendingModifiers.append(token.text)
                    idx += 1
                    continue
                }

                if let kind = declarationKind(for: token.text),
                   let nameIdx = nextNonNewline(from: idx + 1),
                   tokens[nameIdx].kind == .identifier || tokens[nameIdx].kind == .backtickIdentifier {
                    let nameTok = tokens[nameIdx]
                    let cleanName = nameTok.text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
                    let enclosing = currentEnclosing()
                    let qualified = enclosing.map { "\($0).\(cleanName)" } ?? cleanName
                    let conformances: [String] = [.class, .struct, .enum, .protocol, .actor, .extension].contains(kind)
                        ? parseConformances(from: nameIdx + 1)
                        : []

                    let decl = SymbolDeclaration(
                        name: cleanName,
                        qualifiedName: qualified,
                        kind: kind,
                        language: .swift,
                        filePath: path,
                        range: SourceRange(offset: nameTok.offset, length: nameTok.length, line: nameTok.line, column: nameTok.column),
                        enclosingSymbol: enclosing,
                        signature: buildSignatureLine(tokens: tokens, from: idx),
                        documentation: consumeDoc(),
                        conformances: conformances,
                        modifiers: consumeModifiers()
                    )
                    declarations.append(decl)

                    for conf in conformances {
                        let base = conf.split(separator: "<", maxSplits: 1).first.map(String.init) ?? conf
                        let typeName = base.split(separator: ".").last.map(String.init) ?? base
                        if !typeName.isEmpty {
                            references.append(SymbolReference(
                                name: typeName,
                                filePath: path,
                                range: decl.range,
                                enclosingSymbol: enclosing,
                                kind: .conformance
                            ))
                        }
                    }

                    if [.class, .struct, .enum, .protocol, .actor, .extension, .method, .function].contains(kind) {
                        pendingScope = (cleanName, qualified)
                    }
                    idx = nameIdx + 1
                    continue
                }

                if token.text == "init" {
                    let enclosing = currentEnclosing()
                    let qualified = enclosing.map { "\($0).init" } ?? "init"
                    declarations.append(SymbolDeclaration(
                        name: "init",
                        qualifiedName: qualified,
                        kind: .initializer,
                        language: .swift,
                        filePath: path,
                        range: SourceRange(offset: token.offset, length: token.length, line: token.line, column: token.column),
                        enclosingSymbol: enclosing,
                        signature: buildSignatureLine(tokens: tokens, from: idx),
                        documentation: consumeDoc(),
                        modifiers: consumeModifiers()
                    ))
                    pendingScope = ("init", qualified)
                }

                idx += 1
                continue

            case .macro:
                let macroName = String(token.text.dropFirst())
                let range = SourceRange(offset: token.offset, length: token.length, line: token.line, column: token.column)
                references.append(SymbolReference(
                    name: macroName,
                    filePath: path,
                    range: range,
                    enclosingSymbol: currentEnclosing(),
                    kind: .macroUse
                ))
                idx += 1
                continue

            case .identifier, .backtickIdentifier:
                let cleanName = token.text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
                let prev = idx > 0 ? tokens[idx - 1] : nil
                let next = nextNonNewline(from: idx + 1).map { tokens[$0] }
                let qualifier: String?
                if let prev, prev.kind == .punctuation, prev.text == ".", idx >= 2,
                   tokens[idx - 2].kind == .identifier {
                    qualifier = tokens[idx - 2].text
                } else {
                    qualifier = nil
                }

                let refKind: ReferenceKind
                if let next, next.kind == .punctuation, next.text == "(" {
                    refKind = .call
                    if let callSite = parseCallSite(nameToken: token, afterIndex: idx + 1) {
                        frameworkCalls.append(callSite)
                    }
                } else if qualifier != nil {
                    refKind = .memberAccess
                } else if cleanName.first?.isUppercase == true {
                    refKind = .typeReference
                } else {
                    refKind = .identifier
                }

                references.append(SymbolReference(
                    name: cleanName,
                    filePath: path,
                    range: SourceRange(offset: token.offset, length: token.length, line: token.line, column: token.column),
                    enclosingSymbol: currentEnclosing(),
                    kind: refKind,
                    qualifier: qualifier
                ))
                pendingDocLines.removeAll()
                pendingModifiers.removeAll()
                idx += 1
                continue

            default:
                idx += 1
                continue
            }
        }

        let snapshot = FileIndexSnapshot(
            filePath: path,
            language: .swift,
            contentHash: contentHash,
            declarations: declarations,
            references: references,
            imports: Array(Set(imports)).sorted()
        )
        return (snapshot, frameworkCalls)
    }

    private static func declarationKind(for keyword: String) -> SymbolKind? {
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

    private static func cleanDocComment(_ raw: String) -> String {
        if raw.hasPrefix("///") {
            return raw.dropFirst(3).trimmingCharacters(in: .whitespaces)
        }
        var text = raw
        if text.hasPrefix("/**") { text = String(text.dropFirst(3)) }
        if text.hasSuffix("*/") { text = String(text.dropLast(2)) }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unwrapPlainStringLiteral(_ text: String) -> String? {
        guard text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2,
              !text.contains("\\(") else { return nil }
        return String(text.dropFirst().dropLast())
    }

    private static func buildSignatureLine(tokens: [SwiftToken], from start: Int) -> String {
        var parts: [String] = []
        var cursor = start
        while cursor < tokens.count {
            let tok = tokens[cursor]
            if tok.kind == .newline || (tok.kind == .punctuation && tok.text == "{") {
                break
            }
            parts.append(tok.text)
            if parts.count >= 16 { break }
            cursor += 1
        }
        return parts.joined(separator: " ")
    }
}
