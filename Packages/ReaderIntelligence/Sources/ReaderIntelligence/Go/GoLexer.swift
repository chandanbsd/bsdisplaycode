import Foundation

/// Splits Go source into tokens, and adds the semicolons that Go puts at the ends of lines. Unfinished literals end
/// at the end of their line or of the file, so any text can be read.
struct GoLexer {
    static let keywords: Set<String> = [
        "chan", "const", "func", "import", "interface", "map", "package", "struct", "type", "var",
    ]
    static let controlKeywords: Set<String> = [
        "break", "case", "continue", "default", "defer", "else", "fallthrough", "for", "go", "goto", "if", "range",
        "return", "select", "switch",
    ]
    /// Tokens after which the end of a line ends the statement.
    private static let statementEnds: Set<String> = [")", "]", "}", "break", "continue", "fallthrough", "return", "++", "--"]

    private var cursor: SourceCursor
    private var tokens: [CodeToken] = []
    private var last: CodeToken?

    static func tokenize(_ source: String) -> [CodeToken] {
        var lexer = GoLexer(cursor: SourceCursor(source))
        lexer.run()
        return lexer.tokens
    }

    private mutating func run() {
        while let unit = cursor.peek() {
            switch unit {
            case .lineFeed:
                endLine()
                cursor.advance()
            case .space, .tab, .carriageReturn, .formFeed:
                cursor.advance()
            case .slash where cursor.peek(1) == .slash:
                let start = cursor.mark
                cursor.advance { $0 != .lineFeed && $0 != .carriageReturn }
                add(.comment, from: start)
            case .slash where cursor.peek(1) == .asterisk:
                readBlockComment()
            case .doubleQuote, .singleQuote:
                readString(quote: unit)
            case .backtick:
                let start = cursor.mark
                cursor.advance()
                cursor.advance { $0 != .backtick }
                cursor.advance()
                add(.string, from: start)
            case _ where unit.isDigit || (unit == .dot && cursor.peek(1)?.isDigit == true):
                readNumber()
            case _ where Self.isIdentifierStart(unit):
                readWord()
            default:
                readPunctuation()
            }
        }
        endLine()
    }

    private mutating func add(_ kind: CodeToken.Kind, from start: SourceCursor.Mark) {
        let token = CodeToken(kind: kind, range: cursor.range(from: start), text: cursor.text(from: start.index))
        tokens.append(token)
        if kind != .comment { last = token }
    }

    /// Adds the `;` that Go reads at the end of a line. It takes no space in the source.
    private mutating func endLine() {
        guard let token = last else { return }
        last = nil
        let endsStatement = [.identifier, .number, .string].contains(token.kind) || Self.statementEnds.contains(token.text)
        guard endsStatement else { return }
        tokens.append(CodeToken(kind: .punctuation, range: cursor.range(from: cursor.mark), text: ";"))
    }

    private mutating func readBlockComment() {
        let start = cursor.mark
        cursor.advance(2)
        while !cursor.isAtEnd, !cursor.isAt(.asterisk, .slash) { cursor.advance() }
        cursor.advance(2)
        add(.comment, from: start)
    }

    private mutating func readString(quote: UInt16) {
        let start = cursor.mark
        cursor.advance()
        while let unit = cursor.peek(), unit != quote, unit != .lineFeed { cursor.advance(unit == .backslash ? 2 : 1) }
        if cursor.peek() == quote { cursor.advance() }
        add(.string, from: start)
    }

    private mutating func readNumber() {
        let start = cursor.mark
        let isHexadecimal = cursor.peek() == .zero && cursor.peek(1)?.isLetter(in: "x") == true
        while let unit = cursor.peek(), Self.isIdentifierPart(unit) || unit == .dot {
            cursor.advance()
            let hasExponent = unit.isLetter(in: isHexadecimal ? "p" : "e")
            if hasExponent, let sign = cursor.peek(), sign == .plus || sign == .minus { cursor.advance() }
        }
        add(.number, from: start)
    }

    private mutating func readWord() {
        let start = cursor.mark
        cursor.advance(while: Self.isIdentifierPart)
        let word = cursor.text(from: start.index)
        add(Self.keywords.contains(word) ? .keyword : Self.controlKeywords.contains(word) ? .controlKeyword : .identifier, from: start)
    }

    private mutating func readPunctuation() {
        let start = cursor.mark
        let isTwo = cursor.isAt(.colon, .equals) || cursor.isAt(.lessThan, .minus) || cursor.isAt(.plus, .plus)
            || cursor.isAt(.minus, .minus) || cursor.isAt(.equals, .equals) || cursor.isAt(.exclamation, .equals)
            || cursor.isAt(.lessThan, .equals) || cursor.isAt(.greaterThan, .equals) || cursor.isAt(.ampersand, .ampersand)
            || cursor.isAt(.pipe, .pipe)
        cursor.advance(cursor.isAt(.dot, .dot, .dot) ? 3 : isTwo ? 2 : 1)
        add(.punctuation, from: start)
    }

    static func isIdentifierStart(_ unit: UInt16) -> Bool { unit.isASCIILetter || unit == .underscore || unit > 0x7F }

    static func isIdentifierPart(_ unit: UInt16) -> Bool { isIdentifierStart(unit) || unit.isDigit }
}

extension CodeToken {
    /// The text between a string literal's quotes. Escapes stay as written.
    var goStringContents: String {
        guard kind == .string, let quote = text.first else { return "" }
        let body = text.dropFirst()
        return String(body.last == quote ? body.dropLast() : body)
    }

    /// Whether the token is a string, and not a single character.
    var isGoString: Bool { kind == .string && !text.hasPrefix("'") }
}
