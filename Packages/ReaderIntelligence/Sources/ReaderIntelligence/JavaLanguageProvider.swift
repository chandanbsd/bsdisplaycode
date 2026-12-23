import Foundation

public struct JavaContext: Codable, Hashable, Sendable {
    public internal(set) var package = ""
    var scopeEnds: [Int: Int] = [:]
    var types: [Int: String] = [:]
    var arity: [Int: Int] = [:]
    var annotations: [Int: [String: String]] = [:]
}

public struct JavaLanguageProvider: LanguageProvider {
    public let descriptor = LanguageRegistry.builtIn.descriptor(for: .java)!
    public init() {}

    private struct Token {
        let text: String
        let range: SourceRange
        let kind: String
    }

    private static let keywords = Set("""
    abstract assert boolean byte char class const double enum extends final float implements import instanceof
    int interface long native new package private protected public short static strictfp super synchronized
    this throws transient void volatile true false null record sealed permits var module requires exports
    """.split(separator: " ").flatMap { $0.split(separator: "\n") }.map(String.init))
    private static let controls = Set("break case catch continue default do else finally for if return switch throw try while yield".split(separator: " ").map(String.init))

    // Match comments and literals before punctuation so their braces never change lexical scope.
    private static let pattern = try! NSRegularExpression(pattern: ####"""
    //([^\r\n]*)|/\*[\s\S]*?(?:\*/|\z)|"""(?:\\[\s\S]|(?!""")[^\\])*(?:"""|\z)|"(?:\\.|[^"\\\r\n])*"?|'(?:\\.|[^'\\\r\n])*'?|[\p{L}_$][\p{L}\p{M}\p{N}_$]*|[0-9][\w.]*|\S
    """####)

    private func tokenize(_ source: String) -> [Token] {
        let text = source as NSString
        var result: [Token] = []
        var line = 1, start = 0, cursor = 0
        Self.pattern.enumerateMatches(in: source, range: NSRange(location: 0, length: text.length)) { match, _, _ in
            guard let r = match?.range else { return }
            while cursor < r.location {
                let c = text.character(at: cursor)
                cursor += 1
                if c == 10 || (c == 13 && (cursor == text.length || text.character(at: cursor) != 10)) {
                    line += 1
                    start = cursor
                }
            }
            let value = text.substring(with: r)
            let kind: String
            if value.hasPrefix("//") || value.hasPrefix("/*") { kind = "comment" }
            else if value.first == "\"" || value.first == "'" { kind = "string" }
            else if Self.controls.contains(value) { kind = "controlKeyword" }
            else if Self.keywords.contains(value) { kind = "keyword" }
            else if value.first?.isNumber == true { kind = "number" }
            else if value.first?.isLetter == true || value.first == "_" || value.first == "$" { kind = "identifier" }
            else { kind = "" }
            result.append(Token(text: value, range: SourceRange(offset: r.location, length: r.length,
                line: line, column: r.location - start + 1), kind: kind))
        }
        return result
    }

    public func highlight(source: String, path: String) -> [SourceHighlightSpan] {
        let tokens = tokenize(source)
        return tokens.indices.compactMap { i in
            let t = tokens[i]
            guard !t.kind.isEmpty else { return nil }
            let identifier = t.kind == "identifier"
            var role = t.kind
            if identifier {
                if t.text.first?.isUppercase == true { role = "type" }
                else if i + 1 < tokens.count, tokens[i + 1].text == "(" { role = "method" }
            }
            return SourceHighlightSpan(offset: t.range.offset, length: t.range.length, kind: role,
                link: identifier || (role == "string" && i > 0 && tokens[i-1].text == "(") ? true : nil)
        }
    }

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        let tokens = tokenize(source).filter { $0.kind != "comment" || $0.text.hasPrefix("/**") }
        func word(_ i: Int) -> String { tokens.indices.contains(i) ? tokens[i].text : "" }
        var pairs: [Int: Int] = [:], stack: [Int] = []
        for i in tokens.indices {
            switch word(i) {
            case "(", "{": stack.append(i)
            case ")", "}":
                if let open = stack.popLast() { pairs[open] = i; pairs[i] = open }
            default: break
            }
        }
        func arity(_ open: Int) -> Int? {
            guard let end = pairs[open], end > open else { return nil }
            var count = end == open + 1 ? 0 : 1
            var j = open + 1
            while j < end {
                if word(j) == "," { count += 1 }
                j = max(j, pairs[j] ?? j) + 1
            }
            return count
        }

        var context = JavaContext()
        var imports: [String] = [], declarations: [SymbolDeclaration] = []
        var refs: [SymbolReference] = [], calls: [FrameworkCallSite] = []
        var scopes: [(decl: SymbolDeclaration, end: Int)] = []
        var blocks: [Int] = []
        var doc: String?, modifiers: [String] = [], annotations: [String: String] = [:]
        var skipThrough = -1, assignment = false
        let kinds: [String: SymbolKind] = ["class": .class, "interface": .protocol, "enum": .enum, "record": .struct]
        for i in tokens.indices {
            if i <= skipThrough { continue }
            while let last = scopes.last, last.end <= i { scopes.removeLast() }
            while let end = blocks.last, end <= i { blocks.removeLast() }
            let token = tokens[i], name = token.text, pos = token.range.offset
            let previous = word(i-1), next = word(i+1)
            if token.kind == "comment" {
                doc = String(name.dropFirst(3).dropLast(2)).trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            if name == "import" || name == "package" {
                var j = i + 1
                if word(j) == "static" { j += 1 }
                let first = j
                while j < tokens.count && word(j) != ";" { j += 1 }
                let value = tokens[first..<j].map(\.text).joined()
                if name == "package" { context.package = value }
                else {
                    imports.append(value)
                    if j > first, word(j-1) != "*" {
                        refs.append(SymbolReference(name: word(j-1), filePath: path, range: tokens[j-1].range,
                            kind: .importModule, qualifier: value.split(separator: ".").dropLast().joined(separator: ".")))
                    }
                }
                skipThrough = j
                continue
            }
            if name == "@", next != "interface", i+1 < tokens.count {
                var j = i+1
                while word(j+1) == ".", j+2 < tokens.count { j += 2 }
                let end = word(j+1) == "(" ? pairs[j+1] ?? j : j
                annotations[word(j)] = end > j ? tokens[(j+2)..<end].map(\.text).joined() : ""
                refs.append(SymbolReference(name: word(j), filePath: path, range: tokens[j].range,
                    enclosingSymbol: scopes.last?.decl.qualifiedName, kind: .typeReference))
                skipThrough = end
                continue
            }
            if name == "{" { blocks.append(pairs[i] ?? tokens.count) }
            if [";", "{", "}"].contains(name) {
                doc = nil; modifiers = []; annotations = [:]; assignment = false
            }
            if name == "=" { assignment = true }
            if ["public", "protected", "private", "final", "static", "abstract"].contains(name) { modifiers.append(name) }
            guard token.kind == "identifier" else { continue }
            let parent = scopes.last?.decl
            let inMethod = parent?.kind == .method || parent?.kind == .initializer
            let typePrefix = i > 0 && (tokens[i-1].kind == "identifier" || [">", "]", "void", "int", "double", "float", "long", "short", "boolean", "byte", "char", "var"].contains(previous))
            var kind = kinds[previous]
            var bases: [String] = []
            var end = blocks.last ?? tokens.count
            var signature = name
            if kind != nil {
                var j = i+1, depth = 0, reading = false
                while j < tokens.count && word(j) != "{" && word(j) != ";" {
                    let w = word(j)
                    if w == "<" { depth += 1 }
                    if w == ">" { depth -= 1 }
                    if depth == 0 {
                        if ["extends", "implements"].contains(w) { reading = true }
                        else if w == "permits" { reading = false }
                        else if reading, tokens[j].kind == "identifier", word(j+1) != "." { bases.append(w) }
                    }
                    j += 1
                }
                end = pairs[j] ?? tokens.count
            } else if let parent, !inMethod, next == "(", let close = pairs[i+1],
                      !assignment, previous != ".", previous != "new", typePrefix || parent.name == name {
                kind = parent.name == name ? .initializer : .method
                var j = close + 1
                if word(j) == "throws" {
                    while j < tokens.count && word(j) != "{" && word(j) != ";" { j += 1 }
                }
                end = pairs[j] ?? j
                signature = tokens[i...close].map(\.text).joined(separator: " ")
                context.arity[pos] = arity(i+1)
                context.types[pos] = previous
            } else if parent != nil, typePrefix, ["=", ";", ",", ")"].contains(next),
                      !assignment || next == "=" {
                kind = inMethod ? .variable : .property
                if inMethod { end = min(end, scopes.last!.end) }
                var j = i-1
                if previous == ">" {
                    var depth = 1
                    while j > 0 && depth > 0 {
                        j -= 1
                        if word(j) == ">" { depth += 1 }
                        if word(j) == "<" { depth -= 1 }
                    }
                    j -= 1
                }
                let collection = ["OneToMany", "ManyToMany"].contains { annotations[$0] != nil }
                context.types[pos] = collection && previous == ">" ? word(i-2) : word(j)
            }
            if let kind {
                let owner = parent?.qualifiedName ?? context.package
                let qualified = (owner.isEmpty ? "" : owner + ".") + (kind == .method || kind == .initializer ? signature : name)
                let decl = SymbolDeclaration(name: name, qualifiedName: qualified, kind: kind, language: .java,
                    filePath: path, range: token.range, enclosingSymbol: parent?.qualifiedName, signature: signature,
                    documentation: doc, conformances: bases, modifiers: modifiers)
                declarations.append(decl)
                context.scopeEnds[pos] = end < tokens.count ? tokens[end].range.offset : source.utf16.count
                if !annotations.isEmpty { context.annotations[pos] = annotations }
                doc = nil; annotations = [:]; modifiers = []
                if kind != .property && kind != .variable { scopes.append((decl, end)) }
            } else {
                let call = next == "("
                if call {
                    context.arity[pos] = arity(i+1)
                    let literal = i+2 < tokens.count && tokens[i+2].kind == "string" && word(i+2).hasPrefix("\"")
                        && [",", ")"].contains(word(i+3))
                    let value = literal ? String(word(i+2).dropFirst().dropLast()) : nil
                    calls.append(FrameworkCallSite(callName: name, literalValue: value, range: token.range, filePath: path))
                    if literal {
                        calls.append(FrameworkCallSite(callName: name, literalValue: value, range: tokens[i+2].range, filePath: path))
                        refs.append(SymbolReference(name: name, filePath: path, range: tokens[i+2].range, kind: .resourceLiteral))
                    }
                }
                refs.append(SymbolReference(name: name, filePath: path, range: token.range,
                    enclosingSymbol: parent?.qualifiedName, kind: call ? .call : .identifier,
                    qualifier: previous == "." ? word(i-2) : nil))
            }
        }
        return FileIndexSnapshot(filePath: path, language: .java, contentHash: contentHash,
            declarations: declarations, references: refs, imports: imports, frameworkCalls: calls, java: context)
    }
}
