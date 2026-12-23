import Foundation

/// Records types, functions, references and includes in one C-family file.
///
/// Without a preprocessor or a type checker, a function is recognised by its shape: a name after a type or
/// keyword, a parameter list, and then a body, or a semicolon in a header.
struct CFamilyIndexer {
    static func index(source: String, path: String, contentHash: String, language: LanguageID) -> FileIndexSnapshot {
        var indexer = CFamilyIndexer(tokens: CFamilyLexer.tokenize(source), path: path, language: language)
        while indexer.position < indexer.tokens.count { indexer.readToken() }
        return FileIndexSnapshot(
            filePath: path, language: language, contentHash: contentHash, declarations: indexer.declarations,
            references: indexer.references, imports: indexer.imports.sorted()
        )
    }

    /// Words that may stand between a function's parameters and its body.
    private static let trailingQualifiers: Set<String> = ["const", "noexcept", "override"]

    private let tokens: [CFamilyToken]
    private let path: String
    private let language: LanguageID
    private var position = 0

    private var declarations: [SymbolDeclaration] = []
    private var references: [SymbolReference] = []
    private var imports: Set<String> = []
    private var documentation: [String] = []
    /// The class or protocol between `@interface` and `@end`.
    private var objectiveCContainer: String?

    private init(tokens: [CFamilyToken], path: String, language: LanguageID) {
        self.tokens = tokens
        self.path = path
        self.language = language
    }

    private var isHeader: Bool { language == .objectiveC && path.hasSuffix(".h") }

    private mutating func readToken() {
        let token = tokens[position]
        switch token.kind {
        case .documentation:
            let text = Self.documentationText(token.text)
            if !text.isEmpty { documentation.append(text) }
        case .directive:
            readDirective(token)
        case .keyword:
            readTypeKeyword(token)
        case .identifier:
            readName(token)
        case .controlKeyword, .string, .number, .comment, .punctuation, .newline:
            break
        }
        position += 1
    }

    // MARK: - Directives

    private mutating func readDirective(_ token: CFamilyToken) {
        // `#  include` is the same directive as `#include`.
        switch token.text.filter({ !$0.isWhitespace }) {
        case "#include", "#import":
            if let header = nextIndex(after: position) { readInclude(at: header) }
        case "@interface", "@implementation", "@protocol":
            readObjectiveCContainer(as: token.text == "@protocol" ? .protocol : .class)
        case "@end":
            objectiveCContainer = nil
            documentation.removeAll()
        default:
            break
        }
    }

    private mutating func readInclude(at index: Int) {
        if tokens[index].kind == .string {
            imports.insert(tokens[index].text.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
        } else if tokens[index].text == "<" {
            let header = tokens[(index + 1)...].prefix { $0.text != ">" && $0.kind != .newline }.map(\.text).joined()
            if !header.isEmpty { imports.insert(header) }
        }
    }

    private mutating func readObjectiveCContainer(as kind: SymbolKind) {
        guard let nameIndex = nextIndex(after: position), tokens[nameIndex].kind == .identifier else { return }
        var conformances: [String] = []
        if let separator = nextIndex(after: nameIndex), [":", "<"].contains(tokens[separator].text) {
            conformances = tokens[(separator + 1)...]
                .prefix { $0.kind != .newline && $0.text != "{" && $0.text != ";" }
                .filter { $0.kind == .identifier }.map(\.text)
        }
        declare(tokens[nameIndex], as: kind, conformances: conformances)
        objectiveCContainer = tokens[nameIndex].text
        position = nameIndex
    }

    // MARK: - Names

    /// Records `struct name { ... }` and forward declarations. Any other `struct name` only uses the type.
    private mutating func readTypeKeyword(_ token: CFamilyToken) {
        guard let kind = Self.typeKind(introducedBy: token.text) else { return }
        // `enum class Color` is one enumeration, and `class API_EXPORT Reader` names its class last.
        var nameIndex: Int?
        var end = nextIndex(after: position)
        while let index = end, tokens[index].kind == .identifier || ["class", "struct", "final"].contains(tokens[index].text) {
            if tokens[index].kind == .identifier { nameIndex = index }
            end = nextIndex(after: index)
        }
        guard let nameIndex, let end else { return }
        if ["{", ":"].contains(tokens[end].text) {
            declare(tokens[nameIndex], as: kind)
            position = nameIndex
        } else if tokens[end].text == ";", nextIndex(after: nameIndex) == end {
            declare(tokens[nameIndex], as: kind, isForward: true)
            position = nameIndex
        }
    }

    private static func typeKind(introducedBy keyword: String) -> SymbolKind? {
        switch keyword {
        case "struct", "union": .struct
        case "class": .class
        case "enum": .enum
        case "namespace": .module
        default: nil
        }
    }

    private mutating func readName(_ token: CFamilyToken) {
        let open = nextIndex(after: position).flatMap { tokens[$0].isPunctuation("(") ? $0 : nil }
        if let open, followsType(), let end = functionEnd(openIndex: open) {
            declare(token, as: .function, enclosingSymbol: objectiveCContainer, isForward: tokens[end].text == ";")
        }
        let kind: ReferenceKind = if open != nil { .call }
            else if token.text.first?.isUppercase == true { .typeReference }
            else { .identifier }
        references.append(SymbolReference(
            name: token.text, filePath: path, range: token.range, enclosingSymbol: objectiveCContainer, kind: kind
        ))
        documentation.removeAll()
    }

    private mutating func declare(
        _ name: CFamilyToken, as kind: SymbolKind, enclosingSymbol: String? = nil, conformances: [String] = [],
        isForward: Bool = false
    ) {
        declarations.append(SymbolDeclaration(
            name: name.text, kind: kind, language: language, filePath: path, range: name.range,
            enclosingSymbol: enclosingSymbol,
            documentation: documentation.isEmpty ? nil : documentation.joined(separator: "\n"),
            conformances: conformances, modifiers: isForward ? [SymbolDeclaration.forwardModifier] : []
        ))
        documentation.removeAll()
    }

    // MARK: - Looking around

    private func nextIndex(after index: Int) -> Int? {
        tokens[(index + 1)...].firstIndex { ![.newline, .comment, .documentation].contains($0.kind) }
    }

    /// Whether the name at `position` comes right after something that can be its return type.
    private func followsType() -> Bool {
        guard position > 0 else { return false }
        let previous = tokens[position - 1]
        return previous.kind == .keyword || previous.kind == .identifier || previous.text == "*" || previous.text == "&"
    }

    /// The token after a function's parameters: the brace of its body, or in a header the semicolon of its
    /// prototype. Returns `nil` when this is a call and not a declaration.
    private func functionEnd(openIndex: Int) -> Int? {
        var depth = 0
        for index in openIndex..<tokens.count {
            if tokens[index].text == "(" { depth += 1 }
            if tokens[index].text == ")" { depth -= 1 }
            guard depth == 0 else { continue }
            let next = tokens[(index + 1)...].firstIndex {
                $0.kind != .newline && !Self.trailingQualifiers.contains($0.text)
            }
            return next.flatMap { tokens[$0].text == "{" || (isHeader && tokens[$0].text == ";") ? $0 : nil }
        }
        return nil
    }

    private static func documentationText(_ comment: String) -> String {
        comment.hasPrefix("///")
            ? comment.dropFirst(3).trimmingCharacters(in: .whitespaces)
            : comment.trimmingCharacters(in: CharacterSet(charactersIn: "/* \t\r\n"))
    }
}
