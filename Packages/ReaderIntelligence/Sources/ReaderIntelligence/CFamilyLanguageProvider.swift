import Foundation

/// Zero-dependency highlighter and declaration/reference indexer for Objective-C, Objective-C++,
/// C, C++, and Metal source files. Uses UTF-16 offsets matching `NSString` and `UITextView`.
public struct CFamilyLanguageProvider: LanguageProvider, Sendable {
    public let descriptor: LanguageDescriptor

    public init(languageID: LanguageID) {
        self.descriptor = LanguageRegistry.builtIn.descriptor(for: languageID)
            ?? LanguageDescriptor(id: languageID, displayName: languageID.rawValue, kind: .source, capabilities: [.syntaxHighlighting])
    }

    private static let controlKeywords: Set<String> = [
        "if", "else", "switch", "case", "default", "for", "while", "do",
        "return", "break", "continue", "goto", "try", "catch", "throw",
        "co_await", "co_return", "co_yield", "discard_fragment",
    ]

    private static let baseKeywords: Set<String> = [
        "auto", "bool", "char", "class", "const", "constexpr", "consteval",
        "decltype", "delete", "double", "enum", "explicit", "extern", "false",
        "float", "friend", "inline", "int", "long", "mutable", "namespace",
        "new", "noexcept", "nullptr", "NULL", "operator", "override", "final",
        "private", "protected", "public", "register", "short", "signed",
        "sizeof", "static", "static_assert", "struct", "template", "this",
        "true", "typedef", "typename", "union", "unsigned", "using", "virtual",
        "void", "volatile", "wchar_t", "id", "instancetype", "BOOL", "YES", "NO",
        "nil", "Nil", "self", "super", "SEL", "IMP", "Class", "NS_ASSUME_NONNULL_BEGIN",
        "NS_ASSUME_NONNULL_END", "CF_EXPORT", "FOUNDATION_EXPORT", "UIKIT_EXTERN",
        // Metal qualifiers
        "kernel", "vertex", "fragment", "device", "constant", "thread", "threadgroup",
        "metal", "float2", "float3", "float4", "float4x4", "half", "half2", "half3", "half4",
        "uint", "uint2", "uint3", "uint4", "int2", "int3", "int4", "texture2d", "sampler",
    ]

    private static let objCAtDirectives: Set<String> = [
        "interface", "implementation", "protocol", "end", "property", "synthesize",
        "dynamic", "selector", "class", "public", "private", "protected", "package",
        "optional", "required", "autoreleasepool", "synchronized", "try", "catch",
        "finally", "throw", "encode", "available", "compatibility_alias", "import",
    ]

    private struct Token {
        enum Kind {
            case keyword, controlKeyword, directive, string, number, comment, docComment, identifier, punctuation, newline
        }
        let kind: Kind
        let offset: Int
        let length: Int
        let line: Int
        let column: Int
        let text: String
    }

    private func tokenize(_ source: String) -> [Token] {
        let chars = Array(source.utf16)
        let count = chars.count
        var index = 0
        var line = 1
        var col = 1
        var tokens: [Token] = []

        func slice(_ start: Int, _ end: Int) -> String {
            String(decoding: chars[start..<end], as: UTF16.self)
        }

        func advance(_ n: Int = 1) {
            for _ in 0..<n where index < count {
                let u = chars[index]
                index += 1
                if u == 0x0A {
                    line += 1
                    col = 1
                } else {
                    col += 1
                }
            }
        }

        func emit(_ kind: Token.Kind, start: Int, startLine: Int, startCol: Int) {
            tokens.append(Token(kind: kind, offset: start, length: index - start, line: startLine, column: startCol, text: slice(start, index)))
        }

        while index < count {
            let start = index
            let startLine = line
            let startCol = col
            let u = chars[index]

            if u == 0x20 || u == 0x09 || u == 0x0D {
                advance(1)
                continue
            }
            if u == 0x0A {
                advance(1)
                emit(.newline, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Line / doc comment
            if u == 0x2F && index + 1 < count && chars[index + 1] == 0x2F {
                let isDoc = index + 2 < count && chars[index + 2] == 0x2F
                while index < count && chars[index] != 0x0A { advance(1) }
                emit(isDoc ? .docComment : .comment, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Block / doc comment
            if u == 0x2F && index + 1 < count && chars[index + 1] == 0x2A {
                let isDoc = index + 2 < count && chars[index + 2] == 0x2A
                    && !(index + 3 < count && chars[index + 3] == 0x2F)
                advance(2)
                while index < count {
                    if chars[index] == 0x2A && index + 1 < count && chars[index + 1] == 0x2F {
                        advance(2)
                        break
                    }
                    advance(1)
                }
                emit(isDoc ? .docComment : .comment, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Preprocessor directive
            if u == 0x23 { // '#'
                advance(1)
                while index < count && (chars[index] == 0x20 || chars[index] == 0x09) { advance(1) }
                while index < count && isIdentContinue(chars[index]) { advance(1) }
                emit(.directive, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Objective-C `@directive` or `@"string"`
            if u == 0x40 { // '@'
                if index + 1 < count && chars[index + 1] == 0x22 {
                    advance(2)
                    scanQuoted(delimiter: 0x22)
                    emit(.string, start: start, startLine: startLine, startCol: startCol)
                    continue
                }
                if index + 1 < count && isIdentStart(chars[index + 1]) {
                    advance(1)
                    while index < count && isIdentContinue(chars[index]) { advance(1) }
                    let word = slice(start + 1, index)
                    emit(Self.objCAtDirectives.contains(word) ? .directive : .keyword, start: start, startLine: startLine, startCol: startCol)
                    continue
                }
            }

            // Strings and character literals
            if u == 0x22 || u == 0x27 {
                advance(1)
                scanQuoted(delimiter: u)
                emit(.string, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Numbers
            if u >= 0x30 && u <= 0x39 {
                while index < count && isNumberChar(chars[index]) { advance(1) }
                emit(.number, start: start, startLine: startLine, startCol: startCol)
                continue
            }

            // Identifiers & keywords
            if isIdentStart(u) {
                while index < count && isIdentContinue(chars[index]) { advance(1) }
                let word = slice(start, index)
                if Self.controlKeywords.contains(word) {
                    emit(.controlKeyword, start: start, startLine: startLine, startCol: startCol)
                } else if Self.baseKeywords.contains(word) {
                    emit(.keyword, start: start, startLine: startLine, startCol: startCol)
                } else {
                    emit(.identifier, start: start, startLine: startLine, startCol: startCol)
                }
                continue
            }

            advance(1)
            emit(.punctuation, start: start, startLine: startLine, startCol: startCol)
        }

        func scanQuoted(delimiter: UInt16) {
            while index < count {
                let c = chars[index]
                if c == 0x5C { // '\'
                    advance(min(2, count - index))
                    continue
                }
                if c == delimiter {
                    advance(1)
                    return
                }
                if c == 0x0A { return }
                advance(1)
            }
        }

        return tokens
    }

    public func highlight(source: String, path: String = "") -> [SourceHighlightSpan] {
        let tokens = tokenize(source).filter { $0.kind != .newline }
        var spans: [SourceHighlightSpan] = []
        spans.reserveCapacity(tokens.count)

        let typeIntroducers: Set<String> = ["struct", "class", "enum", "union", "namespace", "@interface", "@implementation", "@protocol", "@class"]

        for idx in tokens.indices {
            let tok = tokens[idx]
            let prev = idx > 0 ? tokens[idx - 1] : nil
            let next = idx + 1 < tokens.count ? tokens[idx + 1] : nil

            switch tok.kind {
            case .keyword:
                spans.append(SourceHighlightSpan(offset: tok.offset, length: tok.length, kind: "keyword"))
            case .controlKeyword:
                spans.append(SourceHighlightSpan(offset: tok.offset, length: tok.length, kind: "controlKeyword"))
            case .directive:
                spans.append(SourceHighlightSpan(offset: tok.offset, length: tok.length, kind: "directive"))
            case .string:
                spans.append(SourceHighlightSpan(offset: tok.offset, length: tok.length, kind: "string"))
            case .number:
                spans.append(SourceHighlightSpan(offset: tok.offset, length: tok.length, kind: "number"))
            case .comment, .docComment:
                spans.append(SourceHighlightSpan(offset: tok.offset, length: tok.length, kind: "comment"))
            case .identifier:
                let kind: String
                if let prev, typeIntroducers.contains(prev.text) {
                    kind = "type"
                } else if let next, next.kind == .punctuation && next.text == "(" {
                    kind = "method"
                } else if tok.text.first?.isUppercase == true && tok.text.count > 1 {
                    kind = "type"
                } else {
                    kind = "identifier"
                }
                spans.append(SourceHighlightSpan(offset: tok.offset, length: tok.length, kind: kind, link: true))
            case .punctuation, .newline:
                break
            }
        }
        return spans
    }

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        let tokens = tokenize(source)
        var declarations: [SymbolDeclaration] = []
        var references: [SymbolReference] = []
        var imports: [String] = []
        var pendingDoc: [String] = []
        var activeObjCContainer: String?

        func nextMeaningful(from start: Int) -> Int? {
            var i = start
            while i < tokens.count {
                if tokens[i].kind != .newline && tokens[i].kind != .comment && tokens[i].kind != .docComment {
                    return i
                }
                i += 1
            }
            return nil
        }

        func consumeDoc() -> String? {
            guard !pendingDoc.isEmpty else { return nil }
            let result = pendingDoc.joined(separator: "\n")
            pendingDoc.removeAll()
            return result
        }

        var idx = 0
        while idx < tokens.count {
            let tok = tokens[idx]
            switch tok.kind {
            case .docComment:
                let cleaned = tok.text.hasPrefix("///")
                    ? tok.text.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    : tok.text.trimmingCharacters(in: CharacterSet(charactersIn: "/* \t\r\n"))
                if !cleaned.isEmpty { pendingDoc.append(cleaned) }
                idx += 1
                continue

            case .directive:
                if tok.text == "@end" {
                    activeObjCContainer = nil
                    pendingDoc.removeAll()
                } else if tok.text == "#include" || tok.text == "#import" {
                    if let headerIdx = nextMeaningful(from: idx + 1) {
                        if tokens[headerIdx].kind == .string {
                            imports.append(tokens[headerIdx].text.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
                        } else if tokens[headerIdx].text == "<" {
                            var name = ""
                            var c = headerIdx + 1
                            while c < tokens.count && tokens[c].text != ">" && tokens[c].kind != .newline {
                                name += tokens[c].text
                                c += 1
                            }
                            if !name.isEmpty { imports.append(name) }
                        }
                    }
                } else if ["@interface", "@protocol", "@implementation"].contains(tok.text),
                          let nameIdx = nextMeaningful(from: idx + 1),
                          tokens[nameIdx].kind == .identifier {
                    let nameTok = tokens[nameIdx]
                    let kind: SymbolKind = tok.text == "@protocol" ? .protocol : .class
                    var conformances: [String] = []
                    if let sepIdx = nextMeaningful(from: nameIdx + 1) {
                        if tokens[sepIdx].text == ":" || tokens[sepIdx].text == "<" {
                            var c = sepIdx + 1
                            while c < tokens.count && tokens[c].kind != .newline && tokens[c].text != "{" && tokens[c].text != ";" {
                                if tokens[c].kind == .identifier {
                                    conformances.append(tokens[c].text)
                                }
                                c += 1
                            }
                        }
                    }
                    declarations.append(SymbolDeclaration(
                        name: nameTok.text,
                        kind: kind,
                        language: descriptor.id,
                        filePath: path,
                        range: SourceRange(offset: nameTok.offset, length: nameTok.length, line: nameTok.line, column: nameTok.column),
                        documentation: consumeDoc(),
                        conformances: conformances
                    ))
                    activeObjCContainer = nameTok.text
                    idx = nameIdx + 1
                    continue
                }
                idx += 1
                continue

            case .keyword:
                if ["struct", "class", "enum", "namespace"].contains(tok.text),
                   let nameIdx = nextMeaningful(from: idx + 1),
                   tokens[nameIdx].kind == .identifier {
                    let nameTok = tokens[nameIdx]
                    let kind: SymbolKind = switch tok.text {
                    case "class": .class
                    case "enum": .enum
                    case "namespace": .module
                    default: .struct
                    }
                    declarations.append(SymbolDeclaration(
                        name: nameTok.text,
                        kind: kind,
                        language: descriptor.id,
                        filePath: path,
                        range: SourceRange(offset: nameTok.offset, length: nameTok.length, line: nameTok.line, column: nameTok.column),
                        documentation: consumeDoc()
                    ))
                    idx = nameIdx + 1
                    continue
                }
                idx += 1
                continue

            case .identifier:
                let nextIdx = nextMeaningful(from: idx + 1)
                let nextTok = nextIdx.map { tokens[$0] }
                let prev = idx > 0 ? tokens[idx - 1] : nil
                let isCall = nextTok?.kind == .punctuation && nextTok?.text == "("
                let range = SourceRange(offset: tok.offset, length: tok.length, line: tok.line, column: tok.column)

                // Heuristic for C/C++/Metal function definitions: identifier followed by `(...)` and `{` (or `;` inside header).
                if isCall, let prev, prev.kind == .keyword || prev.kind == .identifier || prev.text == "*" || prev.text == "&" {
                    let isHeaderDecl = descriptor.id == .objectiveC && (path.hasSuffix(".h") || path.hasSuffix(".hpp"))
                    if !isControlCall(tok.text), hasClosingParenFollowedByBodyOrHeaderEnd(tokens: tokens, openIndex: nextIdx!, allowSemicolon: isHeaderDecl) {
                        declarations.append(SymbolDeclaration(
                            name: tok.text,
                            kind: .function,
                            language: descriptor.id,
                            filePath: path,
                            range: range,
                            enclosingSymbol: activeObjCContainer,
                            documentation: consumeDoc()
                        ))
                    }
                }

                references.append(SymbolReference(
                    name: tok.text,
                    filePath: path,
                    range: range,
                    enclosingSymbol: activeObjCContainer,
                    kind: isCall ? .call : (tok.text.first?.isUppercase == true ? .typeReference : .identifier)
                ))
                pendingDoc.removeAll()
                idx += 1
                continue

            default:
                idx += 1
                continue
            }
        }

        return FileIndexSnapshot(
            filePath: path,
            language: descriptor.id,
            contentHash: contentHash,
            declarations: declarations,
            references: references,
            imports: Array(Set(imports)).sorted()
        )
    }

    private func isControlCall(_ name: String) -> Bool {
        Self.controlKeywords.contains(name)
    }

    private func hasClosingParenFollowedByBodyOrHeaderEnd(tokens: [Token], openIndex: Int, allowSemicolon: Bool) -> Bool {
        var depth = 0
        var i = openIndex
        while i < tokens.count {
            let tok = tokens[i]
            if tok.text == "(" { depth += 1 }
            else if tok.text == ")" {
                depth -= 1
                if depth == 0 {
                    var j = i + 1
                    while j < tokens.count && (tokens[j].kind == .newline || tokens[j].text == "const" || tokens[j].text == "noexcept" || tokens[j].text == "override") {
                        j += 1
                    }
                    guard j < tokens.count else { return false }
                    return tokens[j].text == "{" || (allowSemicolon && tokens[j].text == ";")
                }
            }
            i += 1
        }
        return false
    }

    private func isIdentStart(_ u: UInt16) -> Bool {
        (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F
    }

    private func isIdentContinue(_ u: UInt16) -> Bool {
        isIdentStart(u) || (u >= 0x30 && u <= 0x39)
    }

    private func isNumberChar(_ u: UInt16) -> Bool {
        (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x46) || (u >= 0x61 && u <= 0x66)
            || u == 0x78 || u == 0x58 || u == 0x62 || u == 0x42 || u == 0x2E || u == 0x5F
            || u == 0x66 || u == 0x46 || u == 0x75 || u == 0x55 || u == 0x6C || u == 0x4C
    }
}
