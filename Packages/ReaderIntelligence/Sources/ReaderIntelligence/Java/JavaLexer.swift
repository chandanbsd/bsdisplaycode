import Foundation

struct JavaToken: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case keyword
        case controlKeyword
        case string
        case number
        case comment
        case identifier
        case punctuation
    }

    let kind: Kind
    let range: SourceRange
    let text: String

    var isDocumentation: Bool { kind == .comment && text.hasPrefix("/**") }
}

enum JavaLexer {
    private static let keywords: Set<String> = [
        "abstract", "assert", "boolean", "byte", "char", "class", "const", "double", "enum", "exports", "extends",
        "false", "final", "float", "implements", "import", "instanceof", "int", "interface", "long", "module",
        "native", "new", "null", "package", "permits", "private", "protected", "public", "record", "requires",
        "sealed", "short", "static", "strictfp", "super", "synchronized", "this", "throws", "transient", "true",
        "var", "void", "volatile",
    ]

    private static let controlKeywords: Set<String> = [
        "break", "case", "catch", "continue", "default", "do", "else", "finally", "for", "if", "return", "switch",
        "throw", "try", "while", "yield",
    ]

    /// Comments and literals come before punctuation, so a brace inside one never changes the scope.
    private static let pattern = TextPattern(####"""
    //([^\r\n]*)|/\*[\s\S]*?(?:\*/|\z)|"""(?:\\[\s\S]|(?!""")[^\\])*(?:"""|\z)|"(?:\\.|[^"\\\r\n])*"?|'(?:\\.|[^'\\\r\n])*'?|[\p{L}_$][\p{L}\p{M}\p{N}_$]*|[0-9][\w.]*|\S
    """####)

    static func tokenize(_ source: String) -> [JavaToken] {
        let text = source as NSString
        var tokens: [JavaToken] = []
        var line = 1
        var lineStart = 0
        var scanned = 0
        pattern.forEachMatch(in: source) { range in
            while scanned < range.location {
                let unit = text.character(at: scanned)
                scanned += 1
                let isLineEnd = unit == .lineFeed
                    || (unit == .carriageReturn && (scanned == text.length || text.character(at: scanned) != .lineFeed))
                if isLineEnd {
                    line += 1
                    lineStart = scanned
                }
            }
            let word = text.substring(with: range)
            let position = SourceRange(
                offset: range.location, length: range.length, line: line, column: range.location - lineStart + 1
            )
            tokens.append(JavaToken(kind: kind(of: word), range: position, text: word))
        }
        return tokens
    }

    private static func kind(of word: String) -> JavaToken.Kind {
        if word.hasPrefix("//") || word.hasPrefix("/*") { return .comment }
        if controlKeywords.contains(word) { return .controlKeyword }
        if keywords.contains(word) { return .keyword }
        guard let first = word.first else { return .punctuation }
        if first == "\"" || first == "'" { return .string }
        if first.isNumber { return .number }
        return first.isLetter || first == "_" || first == "$" ? .identifier : .punctuation
    }
}
