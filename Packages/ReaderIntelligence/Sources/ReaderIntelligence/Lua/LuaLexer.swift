import Foundation

/// Splits Lua source into tokens, for every version from 5.1 to 5.5 and for LuaJIT. Unfinished literals end at the end of
/// their line or of the file, so any text can be read.
struct LuaLexer {
    static let keywords: Set<String> = ["and", "false", "function", "local", "nil", "not", "or", "true"]
    static let controlKeywords: Set<String> = [
        "break", "do", "else", "elseif", "end", "for", "if", "in", "repeat", "return", "then", "until", "while",
    ]

    private var cursor: SourceCursor
    private var tokens: [CodeToken] = []

    static func tokenize(_ source: String) -> [CodeToken] {
        var lexer = LuaLexer(cursor: SourceCursor(source))
        lexer.run()
        return lexer.tokens
    }

    private mutating func run() {
        // The first line of a script can say what runs it.
        if cursor.peek() == .hash { readLine(as: .comment, from: cursor.mark) }
        while let unit = cursor.peek() {
            let start = cursor.mark
            switch unit {
            case .space, .tab, .carriageReturn, .lineFeed, .formFeed:
                cursor.advance()
            case .minus where cursor.peek(1) == .minus:
                readComment()
            case .doubleQuote, .singleQuote:
                cursor.advance()
                while let next = cursor.peek(), next != unit, next != .lineFeed {
                    // A backslash can also carry a string over to the next line.
                    cursor.advance(next == .backslash ? 2 : 1)
                }
                if cursor.peek() == unit { cursor.advance() }
                add(.string, from: start)
            case .openBracket where longBracketLevel() != nil:
                readLongBracket()
                add(.string, from: start)
            case _ where unit.isDigit || (unit == .dot && cursor.peek(1)?.isDigit == true):
                readNumber()
            case _ where GoLexer.isIdentifierStart(unit):
                cursor.advance(while: GoLexer.isIdentifierPart)
                let word = cursor.text(from: start.index)
                add(Self.keywords.contains(word) ? .keyword : Self.controlKeywords.contains(word) ? .controlKeyword : .identifier, from: start)
            default:
                let isThree = cursor.isAt(.dot, .dot, .dot)
                let isTwo = [
                    (.equals, .equals), (.ascii("~"), .equals), (.lessThan, .equals), (.greaterThan, .equals), (.dot, .dot), (.colon, .colon),
                    (.lessThan, .lessThan), (.greaterThan, .greaterThan), (.slash, .slash),
                ].contains { (pair: (UInt16, UInt16)) in cursor.isAt(pair.0, pair.1) }
                cursor.advance(isThree ? 3 : isTwo ? 2 : 1)
                add(.punctuation, from: start)
            }
        }
    }

    private mutating func add(_ kind: CodeToken.Kind, from start: SourceCursor.Mark) {
        tokens.append(CodeToken(kind: kind, range: cursor.range(from: start), text: cursor.text(from: start.index)))
    }

    private mutating func readLine(as kind: CodeToken.Kind, from start: SourceCursor.Mark) {
        cursor.advance { $0 != .lineFeed && $0 != .carriageReturn }
        add(kind, from: start)
    }

    private mutating func readComment() {
        let start = cursor.mark
        let isDocumentation = cursor.peek(2) == .minus && cursor.peek(3) != .minus
        cursor.advance(2)
        if longBracketLevel() != nil {
            readLongBracket()
            add(.comment, from: start)
        } else {
            readLine(as: isDocumentation ? .documentation : .comment, from: start)
        }
    }

    /// The number of `=` in `[==[`, or `nil` when the cursor is at no long bracket.
    private func longBracketLevel() -> Int? {
        guard cursor.peek() == .openBracket else { return nil }
        let level = cursor.runLength(of: .equals, from: 1)
        return cursor.peek(level + 1) == .openBracket ? level : nil
    }

    private mutating func readLongBracket() {
        guard let level = longBracketLevel() else { return }
        cursor.advance(level + 2)
        while !cursor.isAtEnd {
            if cursor.peek() == .closeBracket, cursor.runLength(of: .equals, from: 1) == level, cursor.peek(level + 1) == .closeBracket {
                cursor.advance(level + 2)
                return
            }
            cursor.advance()
        }
    }

    private mutating func readNumber() {
        let start = cursor.mark
        let isHexadecimal = cursor.peek() == .zero && cursor.peek(1)?.isLetter(in: "x") == true
        while let unit = cursor.peek(), GoLexer.isIdentifierPart(unit) || (unit == .dot && cursor.peek(1) != .dot) {
            cursor.advance()
            if unit.isLetter(in: isHexadecimal ? "p" : "e"), let sign = cursor.peek(), sign == .plus || sign == .minus { cursor.advance() }
        }
        add(.number, from: start)
    }
}

extension CodeToken {
    /// The text of a Lua string without its quotes or brackets. Escapes stay as written.
    var luaStringContents: String {
        guard kind == .string, let first = text.first else { return "" }
        guard first == "[" else { return String(text.dropFirst().dropLast(text.count > 1 && text.last == first ? 1 : 0)) }
        let level = text.dropFirst().prefix { $0 == "=" }.count + 2
        guard text.count >= level * 2 else { return "" }
        let body = text.dropFirst(level).dropLast(level)
        return String(body.first?.isNewline == true ? body.dropFirst() : body)
    }

    /// Where those contents are, for a string in quotes.
    var luaContentsRange: SourceRange {
        guard text.count >= 2, text.first != "[" else { return range }
        return SourceRange(offset: range.offset + 1, length: range.length - 2, line: range.line, column: range.column + 1)
    }
}
