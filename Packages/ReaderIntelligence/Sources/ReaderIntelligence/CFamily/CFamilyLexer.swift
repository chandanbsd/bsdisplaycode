import Foundation

struct CFamilyToken: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case keyword
        case controlKeyword
        case directive
        case string
        case number
        case comment
        case documentation
        case identifier
        case punctuation
        case newline
    }

    let kind: Kind
    let range: SourceRange
    let text: String

    func isPunctuation(_ symbol: String) -> Bool { kind == .punctuation && text == symbol }
}

/// Splits C, C++, Objective-C and Metal source into tokens. One vocabulary serves all of them: a word that is
/// a keyword in only one language is rarely a name in the others.
struct CFamilyLexer {
    static func tokenize(_ source: String) -> [CFamilyToken] {
        var lexer = CFamilyLexer(cursor: SourceCursor(source))
        while !lexer.cursor.isAtEnd { lexer.scanToken() }
        return lexer.tokens
    }

    static let controlKeywords: Set<String> = [
        "break", "case", "catch", "co_await", "co_return", "co_yield", "continue", "default", "discard_fragment",
        "do", "else", "for", "goto", "if", "return", "switch", "throw", "try", "while",
    ]

    private static let keywords: Set<String> = [
        "BOOL", "CF_EXPORT", "Class", "FOUNDATION_EXPORT", "IMP", "NO", "NS_ASSUME_NONNULL_BEGIN",
        "NS_ASSUME_NONNULL_END", "NULL", "Nil", "SEL", "UIKIT_EXTERN", "YES", "auto", "bool", "char", "class",
        "const", "constant", "consteval", "constexpr", "decltype", "delete", "device", "double", "enum",
        "explicit", "extern", "false", "final", "float", "float2", "float3", "float4", "float4x4", "fragment",
        "friend", "half", "half2", "half3", "half4", "id", "inline", "instancetype", "int", "int2", "int3",
        "int4", "kernel", "long", "metal", "mutable", "namespace", "new", "nil", "noexcept", "nullptr",
        "operator", "override", "private", "protected", "public", "register", "sampler", "self", "short",
        "signed", "sizeof", "static", "static_assert", "struct", "super", "template", "texture2d", "this",
        "thread", "threadgroup", "true", "typedef", "typename", "uint", "uint2", "uint3", "uint4", "union",
        "unsigned", "using", "vertex", "virtual", "void", "volatile", "wchar_t",
    ]

    /// Objective-C words after `@` that act as compiler directives. Any other, such as `@YES`, is a literal.
    private static let objectiveCDirectives: Set<String> = [
        "autoreleasepool", "available", "catch", "class", "compatibility_alias", "dynamic", "encode", "end",
        "finally", "implementation", "import", "interface", "optional", "package", "private", "property",
        "protected", "protocol", "public", "required", "selector", "synchronized", "synthesize", "throw", "try",
    ]

    private var cursor: SourceCursor
    private var tokens: [CFamilyToken] = []

    private init(cursor: SourceCursor) {
        self.cursor = cursor
    }

    private mutating func emit(_ kind: CFamilyToken.Kind, from start: SourceCursor.Mark) {
        tokens.append(CFamilyToken(kind: kind, range: cursor.range(from: start), text: cursor.text(from: start.index)))
    }

    private mutating func scanToken() {
        guard let unit = cursor.peek() else { return }
        let start = cursor.mark
        switch unit {
        case .space, .tab, .carriageReturn:
            cursor.advance()
        case .lineFeed:
            cursor.advance()
            emit(.newline, from: start)
        case .slash where cursor.peek(1) == .slash:
            let kind: CFamilyToken.Kind = cursor.peek(2) == .slash ? .documentation : .comment
            cursor.advance { $0 != .lineFeed }
            emit(kind, from: start)
        case .slash where cursor.peek(1) == .asterisk:
            scanBlockComment()
        case .hash:
            cursor.advance()
            cursor.advance(while: \.isBlank)
            cursor.advance(while: Self.continuesIdentifier)
            emit(.directive, from: start)
        case .at where cursor.peek(1) == .doubleQuote:
            cursor.advance()
            scanQuoted(by: .doubleQuote, from: start)
        case .at where cursor.peek(1).map(Self.startsIdentifier) == true:
            cursor.advance()
            cursor.advance(while: Self.continuesIdentifier)
            let word = cursor.text(from: start.index + 1)
            emit(Self.objectiveCDirectives.contains(word) ? .directive : .keyword, from: start)
        case .doubleQuote, .singleQuote:
            scanQuoted(by: unit, from: start)
        case _ where unit.isDigit:
            cursor.advance(while: Self.continuesNumber)
            emit(.number, from: start)
        case _ where Self.startsIdentifier(unit):
            scanWord()
        default:
            cursor.advance()
            emit(.punctuation, from: start)
        }
    }

    private mutating func scanBlockComment() {
        let start = cursor.mark
        // `/**/` is an empty comment, not documentation.
        let isDocumentation = cursor.peek(2) == .asterisk && cursor.peek(3) != .slash
        cursor.advance(2)
        while !cursor.isAtEnd, !cursor.isAt(.asterisk, .slash) { cursor.advance() }
        cursor.advance(2)
        emit(isDocumentation ? .documentation : .comment, from: start)
    }

    /// Reads from an opening quote to its match. An unterminated literal ends with its line.
    private mutating func scanQuoted(by quote: UInt16, from start: SourceCursor.Mark) {
        cursor.advance()
        while let unit = cursor.peek(), unit != .lineFeed {
            cursor.advance(unit == .backslash ? 2 : 1)
            if unit == quote { break }
        }
        emit(.string, from: start)
    }

    private mutating func scanWord() {
        let start = cursor.mark
        cursor.advance(while: Self.continuesIdentifier)
        let word = cursor.text(from: start.index)
        let kind: CFamilyToken.Kind = if Self.controlKeywords.contains(word) { .controlKeyword }
            else if Self.keywords.contains(word) { .keyword }
            else { .identifier }
        emit(kind, from: start)
    }

    private static func startsIdentifier(_ unit: UInt16) -> Bool {
        unit.isASCIILetter || unit == .underscore
    }

    private static func continuesIdentifier(_ unit: UInt16) -> Bool {
        startsIdentifier(unit) || unit.isDigit
    }

    /// Digits, hexadecimal and binary prefixes, separators and the `u`, `l` and `f` suffixes.
    private static func continuesNumber(_ unit: UInt16) -> Bool {
        unit.isHexDigit || unit == .dot || unit == .underscore || unit.isLetter(in: "xul")
    }
}
