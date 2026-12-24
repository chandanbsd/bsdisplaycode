import Foundation

/// Splits Rust source into tokens. Malformed and unfinished literals end at the end of their line or of the file,
/// so any text can be read.
struct RustLexer {
    static let keywords: Set<String> = [
        "as", "async", "const", "crate", "dyn", "enum", "extern", "false", "fn", "impl", "let", "mod", "move", "mut",
        "pub", "ref", "self", "Self", "static", "struct", "super", "trait", "true", "type", "unsafe", "use", "where",
    ]
    static let controlKeywords: Set<String> = [
        "await", "break", "continue", "else", "for", "if", "in", "loop", "match", "return", "while",
    ]

    private var cursor: SourceCursor
    private var tokens: [CodeToken] = []

    static func tokenize(_ source: String) -> [CodeToken] {
        var lexer = RustLexer(cursor: SourceCursor(source))
        lexer.run()
        return lexer.tokens
    }

    private mutating func run() {
        if cursor.isAt(.hash, .exclamation), cursor.peek(2) != .openBracket { readLineComment() }
        while let unit = cursor.peek() {
            switch unit {
            case .space, .tab, .lineFeed, .carriageReturn, .formFeed:
                cursor.advance()
            case .slash where cursor.peek(1) == .slash:
                readLineComment()
            case .slash where cursor.peek(1) == .asterisk:
                readBlockComment()
            case .doubleQuote:
                readString(prefixLength: 0)
            case .singleQuote:
                readCharacterOrLifetime()
            case _ where unit.isDigit:
                readNumber()
            case _ where Self.isIdentifierStart(unit):
                readWord()
            default:
                readPunctuation()
            }
        }
    }

    private mutating func add(_ kind: CodeToken.Kind, from start: SourceCursor.Mark, text: String? = nil) {
        tokens.append(CodeToken(kind: kind, range: cursor.range(from: start), text: text ?? cursor.text(from: start.index)))
    }

    // MARK: - Comments

    private mutating func readLineComment() {
        let start = cursor.mark
        cursor.advance { $0 != .lineFeed && $0 != .carriageReturn }
        let text = cursor.text(from: start.index)
        add(text.hasPrefix("///") && !text.hasPrefix("////") ? .documentation : .comment, from: start)
    }

    /// Block comments nest.
    private mutating func readBlockComment() {
        let start = cursor.mark
        let isDocumentation = cursor.isAt(.slash, .asterisk, .asterisk) && cursor.peek(3) != .asterisk
            && cursor.peek(3) != .slash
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
        add(isDocumentation ? .documentation : .comment, from: start)
    }

    // MARK: - Literals

    /// A string with escapes, after `prefixLength` letters such as `b`.
    private mutating func readString(prefixLength: Int) {
        let start = cursor.mark
        cursor.advance(prefixLength + 1)
        while let unit = cursor.peek(), unit != .doubleQuote { cursor.advance(unit == .backslash ? 2 : 1) }
        cursor.advance()
        add(.string, from: start)
    }

    /// `r"..."` or `r#"..."#`, whose end has as many `#` as its start.
    private mutating func readRawString(prefixLength: Int, hashes: Int) {
        let start = cursor.mark
        cursor.advance(prefixLength + hashes + 1)
        while !cursor.isAtEnd {
            if cursor.peek() == .doubleQuote, cursor.runLength(of: .hash, from: 1) >= hashes {
                cursor.advance(1 + hashes)
                break
            }
            cursor.advance()
        }
        add(.string, from: start)
    }

    /// `'a'` is a character. `'a` is a lifetime or a loop label.
    private mutating func readCharacterOrLifetime() {
        let start = cursor.mark
        if let next = cursor.peek(1), Self.isIdentifierStart(next) || next.isDigit, cursor.peek(2) != .singleQuote {
            // A character outside the Basic Multilingual Plane takes two units before its closing quote.
            let isWideCharacter = (0xD800...0xDBFF).contains(next) && cursor.peek(3) == .singleQuote
            if !isWideCharacter {
                cursor.advance()
                cursor.advance(while: Self.isIdentifierPart)
                add(.lifetime, from: start)
                return
            }
        }
        readCharacter(prefixLength: 0)
    }

    private mutating func readCharacter(prefixLength: Int) {
        let start = cursor.mark
        cursor.advance(prefixLength + 1)
        while let unit = cursor.peek(), unit != .singleQuote, unit != .lineFeed {
            cursor.advance(unit == .backslash ? 2 : 1)
        }
        if cursor.peek() == .singleQuote { cursor.advance() }
        add(.string, from: start)
    }

    private mutating func readNumber() {
        let start = cursor.mark
        // The `0` and `1` of `pair.0.1` are fields, not a fraction.
        let isField = tokens.last?.text == "."
        let isRadix = cursor.peek() == .zero && cursor.peek(1)?.isLetter(in: "xob") == true
        while let unit = cursor.peek() {
            if Self.isIdentifierPart(unit) {
                let isExponent = !isRadix && !isField && unit.isLetter(in: "e")
                cursor.advance()
                if isExponent, let sign = cursor.peek(), sign == .plus || sign == .minus { cursor.advance() }
            } else if unit == .dot, !isField, !isRadix, cursor.peek(1)?.isDigit == true {
                cursor.advance()
            } else {
                break
            }
        }
        add(.number, from: start)
    }

    // MARK: - Words and punctuation

    private mutating func readWord() {
        if readPrefixedLiteral() { return }
        let start = cursor.mark
        let isRaw = cursor.isAt(.ascii("r"), .hash) && cursor.peek(2).map(Self.isIdentifierStart) == true
        if isRaw { cursor.advance(2) }
        let nameStart = cursor.index
        cursor.advance(while: Self.isIdentifierPart)
        let word = cursor.text(from: nameStart)
        if isRaw {
            add(.identifier, from: start, text: word)
        } else if Self.controlKeywords.contains(word) {
            add(.controlKeyword, from: start)
        } else {
            add(Self.keywords.contains(word) ? .keyword : .identifier, from: start)
        }
    }

    /// `b"..."`, `c"..."`, `b'x'`, and the raw forms `r"..."`, `r#"..."#`, `br"..."` and `cr"..."`.
    private mutating func readPrefixedLiteral() -> Bool {
        guard let first = cursor.peek(), first.isLetter(in: "rbc") else { return false }
        if first != .ascii("r"), cursor.peek(1) == .doubleQuote {
            readString(prefixLength: 1)
            return true
        }
        if first == .ascii("b"), cursor.peek(1) == .singleQuote {
            readCharacter(prefixLength: 1)
            return true
        }
        let prefixLength = first == .ascii("r") ? 1 : 2
        guard cursor.peek(prefixLength - 1) == .ascii("r") else { return false }
        let hashes = cursor.runLength(of: .hash, from: prefixLength)
        guard cursor.peek(prefixLength + hashes) == .doubleQuote else { return false }
        readRawString(prefixLength: prefixLength, hashes: hashes)
        return true
    }

    /// `>` always stands alone, because `>>` can close two generic types.
    private mutating func readPunctuation() {
        let start = cursor.mark
        let isThree = cursor.isAt(.dot, .dot, .equals) || cursor.isAt(.dot, .dot, .dot)
        let isTwo = cursor.isAt(.colon, .colon) || cursor.isAt(.minus, .greaterThan)
            || cursor.isAt(.equals, .greaterThan) || cursor.isAt(.dot, .dot) || cursor.isAt(.pipe, .pipe)
            || cursor.isAt(.ampersand, .ampersand) || cursor.isAt(.equals, .equals)
            || cursor.isAt(.exclamation, .equals) || cursor.isAt(.lessThan, .equals)
        cursor.advance(isThree ? 3 : isTwo ? 2 : 1)
        add(.punctuation, from: start)
    }

    static func isIdentifierStart(_ unit: UInt16) -> Bool {
        unit.isASCIILetter || unit == .underscore || unit > 0x7F
    }

    static func isIdentifierPart(_ unit: UInt16) -> Bool { isIdentifierStart(unit) || unit.isDigit }
}

extension CodeToken {
    /// The text between a string literal's quotes, without its prefix and `#` marks. Escapes stay as written.
    var rustStringContents: String {
        guard let start = text.firstIndex(of: "\""), let end = text.lastIndex(of: "\""), start < end else { return "" }
        return String(text[text.index(after: start)..<end])
    }

    /// Whether the token is a string that can name something, and not a character or byte.
    var isRustString: Bool { kind == .string && text.contains("\"") }
}
