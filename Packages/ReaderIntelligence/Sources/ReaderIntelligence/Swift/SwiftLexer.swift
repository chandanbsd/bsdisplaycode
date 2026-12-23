import Foundation

struct SwiftToken: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case keyword
        case controlKeyword
        case directive
        case attribute
        case macro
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
    func isKeyword(_ word: String) -> Bool { kind == .keyword && text == word }

    /// An identifier without the backticks that let a keyword be a name.
    var name: String { text.trimmingCharacters(in: CharacterSet(charactersIn: "`")) }
}

/// Splits Swift source into tokens in one pass: nested comments, raw and multiline strings, interpolation,
/// directives, attributes and macros. Any input produces tokens, including malformed source.
struct SwiftLexer {
    static func tokenize(_ source: String) -> [SwiftToken] {
        var lexer = SwiftLexer(cursor: SourceCursor(source))
        while !lexer.cursor.isAtEnd { lexer.scanToken() }
        return lexer.tokens
    }

    private static let controlKeywords: Set<String> = [
        "await", "break", "case", "catch", "consume", "continue", "default", "defer", "do", "else", "fallthrough",
        "for", "guard", "if", "in", "repeat", "return", "switch", "throw", "try", "where", "while", "yield",
    ]

    private static let keywords: Set<String> = [
        "Protocol", "Self", "Type", "actor", "any", "as", "associatedtype", "async", "borrowing", "class",
        "consuming", "convenience", "deinit", "didSet", "distributed", "dynamic", "enum", "extension", "false",
        "fileprivate", "final", "func", "get", "import", "indirect", "infix", "init", "inout", "internal", "is",
        "isolated", "lazy", "let", "macro", "mutating", "nil", "nonisolated", "nonmutating", "open", "operator",
        "optional", "override", "package", "postfix", "precedencegroup", "prefix", "private", "protocol",
        "public", "required", "rethrows", "self", "sending", "set", "some", "static", "struct", "subscript",
        "super", "throws", "true", "typealias", "unowned", "var", "weak", "willSet",
    ]

    private static let directives: Set<String> = [
        "available", "column", "dsohandle", "else", "elseif", "endif", "error", "file", "fileID", "filePath",
        "function", "if", "keyPath", "line", "selector", "sourceLocation", "unavailable", "warning",
    ]

    /// How a string literal ends, kept while the lexer reads the code of an interpolation inside it.
    private struct Delimiter {
        let hashCount: Int
        let isMultiline: Bool
    }

    private struct Interpolation {
        let delimiter: Delimiter
        /// The number of open parentheses outside the interpolation.
        let outerDepth: Int
    }

    private var cursor: SourceCursor
    private var tokens: [SwiftToken] = []
    private var interpolations: [Interpolation] = []
    private var parenthesisDepth = 0

    private init(cursor: SourceCursor) {
        self.cursor = cursor
    }

    private mutating func emit(_ kind: SwiftToken.Kind, from start: SourceCursor.Mark) {
        tokens.append(SwiftToken(kind: kind, range: cursor.range(from: start), text: cursor.text(from: start.index)))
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
            let kind: SwiftToken.Kind = cursor.peek(2) == .slash ? .documentation : .comment
            cursor.advance { $0 != .lineFeed }
            emit(kind, from: start)
        case .slash where cursor.peek(1) == .asterisk:
            scanBlockComment()
        case .openParenthesis:
            parenthesisDepth += 1
            cursor.advance()
            emit(.punctuation, from: start)
        case .closeParenthesis:
            scanCloseParenthesis()
        case .hash:
            scanHash()
        case .doubleQuote:
            scanString(hashCount: 0, from: start)
        case .at where cursor.peek(1).map(Self.startsIdentifier) == true:
            cursor.advance()
            cursor.advance(while: Self.continuesIdentifier)
            emit(.attribute, from: start)
        case .backtick where cursor.peek(1).map(Self.startsIdentifier) == true:
            cursor.advance()
            cursor.advance(while: Self.continuesIdentifier)
            if cursor.peek() == .backtick { cursor.advance() }
            emit(.identifier, from: start)
        case _ where unit.isDigit:
            scanNumber()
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
        var depth = 1
        while depth > 0, !cursor.isAtEnd {
            if cursor.isAt(.slash, .asterisk) {
                depth += 1
                cursor.advance(2)
            } else if cursor.isAt(.asterisk, .slash) {
                depth -= 1
                cursor.advance(2)
            } else {
                cursor.advance()
            }
        }
        emit(isDocumentation ? .documentation : .comment, from: start)
    }

    /// A closing parenthesis either is punctuation or ends an interpolation and resumes its string.
    private mutating func scanCloseParenthesis() {
        let start = cursor.mark
        cursor.advance()
        if let interpolation = interpolations.last, parenthesisDepth - 1 == interpolation.outerDepth {
            interpolations.removeLast()
            parenthesisDepth -= 1
            scanStringBody(interpolation.delimiter, from: start)
            return
        }
        parenthesisDepth = max(0, parenthesisDepth - 1)
        emit(.punctuation, from: start)
    }

    /// `#"raw string"#`, `#if`, `#Preview` or a lone `#`.
    private mutating func scanHash() {
        let start = cursor.mark
        let hashCount = cursor.runLength(of: .hash)
        if cursor.peek(hashCount) == .doubleQuote {
            cursor.advance(hashCount)
            scanString(hashCount: hashCount, from: start)
            return
        }
        cursor.advance()
        guard cursor.peek().map(Self.startsIdentifier) == true else {
            emit(.punctuation, from: start)
            return
        }
        cursor.advance(while: Self.continuesIdentifier)
        emit(Self.directives.contains(cursor.text(from: start.index + 1)) ? .directive : .macro, from: start)
    }

    private mutating func scanString(hashCount: Int, from start: SourceCursor.Mark) {
        let isMultiline = cursor.isAt(.doubleQuote, .doubleQuote, .doubleQuote)
        cursor.advance(isMultiline ? 3 : 1)
        scanStringBody(Delimiter(hashCount: hashCount, isMultiline: isMultiline), from: start)
    }

    /// Reads up to the closing delimiter, or up to an interpolation, whose code is then lexed as ordinary tokens.
    private mutating func scanStringBody(_ delimiter: Delimiter, from start: SourceCursor.Mark) {
        let quoteCount = delimiter.isMultiline ? 3 : 1
        while let unit = cursor.peek() {
            if unit == .backslash {
                let hashes = cursor.runLength(of: .hash, from: 1)
                guard hashes == delimiter.hashCount else {
                    cursor.advance()
                    continue
                }
                let startsInterpolation = cursor.peek(1 + hashes) == .openParenthesis
                cursor.advance(2 + hashes)
                if startsInterpolation {
                    interpolations.append(Interpolation(delimiter: delimiter, outerDepth: parenthesisDepth))
                    parenthesisDepth += 1
                    emit(.string, from: start)
                    return
                }
            } else if cursor.runLength(of: .doubleQuote) >= quoteCount,
                      cursor.runLength(of: .hash, from: quoteCount) >= delimiter.hashCount {
                cursor.advance(quoteCount + delimiter.hashCount)
                break
            } else if unit == .lineFeed, !delimiter.isMultiline {
                // An unterminated string ends with its line, so one missing quote does not color the whole file.
                break
            } else {
                cursor.advance()
            }
        }
        emit(.string, from: start)
    }

    private mutating func scanNumber() {
        let start = cursor.mark
        if cursor.peek() == .zero, cursor.peek(1)?.isLetter(in: "xbo") == true { cursor.advance(2) }
        while let unit = cursor.peek(), Self.continuesNumber(unit) {
            if unit.isLetter(in: "ep"), cursor.peek(1) == .plus || cursor.peek(1) == .minus {
                cursor.advance(2)
            } else if unit == .dot, cursor.peek(1)?.isDigit != true {
                // `1...5` is a range and `1.description` is a member access.
                break
            } else {
                cursor.advance()
            }
        }
        emit(.number, from: start)
    }

    private mutating func scanWord() {
        let start = cursor.mark
        cursor.advance(while: Self.continuesIdentifier)
        let word = cursor.text(from: start.index)
        let kind: SwiftToken.Kind = if Self.controlKeywords.contains(word) { .controlKeyword }
            else if Self.keywords.contains(word) { .keyword }
            else { .identifier }
        emit(kind, from: start)
    }

    private static func startsIdentifier(_ unit: UInt16) -> Bool {
        unit.isASCIILetter || unit == .underscore || unit >= 0x80
    }

    private static func continuesIdentifier(_ unit: UInt16) -> Bool {
        startsIdentifier(unit) || unit.isDigit || unit == .dollar
    }

    private static func continuesNumber(_ unit: UInt16) -> Bool {
        unit.isHexDigit || unit == .underscore || unit == .dot || unit.isLetter(in: "p")
    }
}
