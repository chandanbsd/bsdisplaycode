import Foundation

/// Zero-dependency Python lexer. It is total: any input, including malformed or truncated source,
/// produces tokens and ends. It never runs or imports the code it reads.
///
/// Logical lines follow Python's rules, so a signature or call that spans several physical lines is
/// one run of tokens ending in a single `.newline`. The lexer reports each logical line's indentation
/// so the indexer can find scopes without tracking `INDENT` and `DEDENT` tokens.
enum PythonLexer {
    static let controlKeywords: Set<String> = [
        "if", "elif", "else", "for", "while", "try", "except", "finally", "with", "return",
        "break", "continue", "raise", "yield", "await", "assert", "pass", "match", "case",
    ]

    static let keywords: Set<String> = [
        "False", "None", "True", "and", "as", "async", "class", "def", "del", "from", "global",
        "import", "in", "is", "lambda", "nonlocal", "not", "or", "self", "cls", "type",
    ]

    /// Words that are keywords only in some positions: `match`, `case` and `type` are ordinary names
    /// everywhere else, so the lexer reports them as identifiers unless the line shape says otherwise.
    static let softKeywords: Set<String> = ["match", "case", "type"]

    static func tokenize(_ source: String) -> [PythonToken] {
        var state = LexerState(source)
        state.run(until: state.cursor.units.count)
        return state.classifySoftKeywords()
    }

    // MARK: - Implementation

    private struct LexerState {
        var cursor: SourceCursor
        var bracketDepth = 0
        var pendingLineStart = true
        var currentIndent = 0
        var measuringIndent = true
        var tokens: [PythonToken] = []

        init(_ source: String) {
            cursor = SourceCursor(source)
        }

        // MARK: Characters

        func isIdentStart(_ unit: UInt16) -> Bool {
            unit.isASCIILetter || unit == .underscore || unit >= 0x80
        }

        func isIdentContinue(_ unit: UInt16) -> Bool {
            isIdentStart(unit) || unit.isDigit
        }

        mutating func emit(
            _ kind: PythonToken.Kind,
            from start: SourceCursor.Mark,
            interpolated: Bool = false
        ) {
            guard cursor.index > start.index || kind == .newline else { return }
            var isStart = false
            if kind != .comment && kind != .newline && pendingLineStart && bracketDepth == 0 {
                isStart = true
                pendingLineStart = false
            }
            tokens.append(PythonToken(
                kind: kind, range: cursor.range(from: start), text: cursor.text(from: start.index), isLineStart: isStart, indent: isStart ? currentIndent : 0,
                isInterpolated: interpolated
            ))
        }

        // MARK: Main loop

        mutating func run(until end: Int) {
            while cursor.index < end {
                let start = cursor.mark
                let u = cursor.units[cursor.index]

                // Indentation accumulates only before the first token of a physical line.
                if u == .space {
                    if measuringIndent { currentIndent += 1 }
                    cursor.advance()
                    continue
                }
                if u == .tab {
                    if measuringIndent { currentIndent = (currentIndent / 8 + 1) * 8 }
                    cursor.advance()
                    continue
                }
                if u == .formFeed {
                    if measuringIndent { currentIndent = 0 }
                    cursor.advance()
                    continue
                }
                if u == .carriageReturn {
                    cursor.advance()
                    continue
                }

                if u == .backslash, let n = cursor.peek(1), n == .lineFeed || n == .carriageReturn {
                    // Explicit line continuation joins the next physical line.
                    cursor.advance(2)
                    if n == .carriageReturn, cursor.peek() == .lineFeed { cursor.advance() }
                    measuringIndent = false
                    continue
                }

                if u == .lineFeed {
                    cursor.advance()
                    if bracketDepth == 0 {
                        if !pendingLineStart {
                            emitNewline(at: start)
                        }
                        pendingLineStart = true
                        currentIndent = 0
                        measuringIndent = true
                    }
                    continue
                }

                measuringIndent = false

                if u == .hash { // '#'
                    while cursor.index < end && cursor.units[cursor.index] != .lineFeed { cursor.advance() }
                    emit(.comment, from: start)
                    continue
                }

                if let prefix = stringPrefix() {
                    lexString(prefix: prefix, from: start)
                    continue
                }

                if u.isDigit || (u == .dot && cursor.peek(1)?.isDigit == true) {
                    lexNumber()
                    emit(.number, from: start)
                    continue
                }

                if isIdentStart(u) {
                    while cursor.index < end && isIdentContinue(cursor.units[cursor.index]) { cursor.advance() }
                    let word = cursor.text(from: start.index)
                    let kind: PythonToken.Kind
                    if controlKeywords.contains(word) && !softKeywords.contains(word) {
                        kind = .controlKeyword
                    } else if keywords.contains(word) && !softKeywords.contains(word) {
                        kind = .keyword
                    } else {
                        kind = .identifier
                    }
                    emit(kind, from: start)
                    continue
                }

                switch u {
                case .openParenthesis, .openBracket, .openBrace: // ( [ {
                    cursor.advance()
                    emit(.punctuation, from: start)
                    bracketDepth += 1
                case .closeParenthesis, .closeBracket, .closeBrace: // ) ] }
                    if bracketDepth > 0 { bracketDepth -= 1 }
                    cursor.advance()
                    emit(.punctuation, from: start)
                default:
                    cursor.advance(operatorLength(at: cursor.index))
                    emit(.punctuation, from: start)
                }
            }
        }

        mutating func emitNewline(at start: SourceCursor.Mark) {
            tokens.append(PythonToken(
                kind: .newline, range: SourceRange(offset: start.index, length: 1, line: start.line, column: start.column),
                text: "\n", isLineStart: false, indent: 0, isInterpolated: false
            ))
        }

        func operatorLength(at i: Int) -> Int {
            let a = cursor.units[i]
            let b: UInt16? = i + 1 < cursor.units.count ? cursor.units[i + 1] : nil
            let c: UInt16? = i + 2 < cursor.units.count ? cursor.units[i + 2] : nil
            // `**=`, `//=`, `>>=`, `<<=`, `...`
            if let b, let c, c == .equals, (a == .asterisk && b == .asterisk) || (a == .slash && b == .slash)
                || (a == .greaterThan && b == .greaterThan) || (a == .lessThan && b == .lessThan) {
                return 3
            }
            if a == .dot, b == .dot, c == .dot { return 3 }
            guard let b else { return 1 }
            switch (a, b) {
            case (.minus, .greaterThan), (.colon, .equals), (.equals, .equals), (.exclamation, .equals), (.lessThan, .equals), (.greaterThan, .equals),
                 (.plus, .equals), (.minus, .equals), (.asterisk, .equals), (.slash, .equals), (.percent, .equals), (.ampersand, .equals),
                 (.pipe, .equals), (.caret, .equals), (.at, .equals), (.asterisk, .asterisk), (.slash, .slash), (.lessThan, .lessThan),
                 (.greaterThan, .greaterThan), (.lessThan, .greaterThan):
                return 2
            default:
                return 1
            }
        }

        // MARK: Numbers

        mutating func lexNumber() {
            if cursor.peek() == .zero, let n = cursor.peek(1), n.isLetter(in: "xob") {
                cursor.advance(2)
                while let u = cursor.peek(), isIdentContinue(u) { cursor.advance() }
                return
            }
            while let u = cursor.peek(), u.isDigit || u == .underscore { cursor.advance() }
            if cursor.peek() == .dot, cursor.peek(1) != .dot {
                cursor.advance()
                while let u = cursor.peek(), u.isDigit || u == .underscore { cursor.advance() }
            }
            if cursor.peek()?.isLetter(in: "e") == true {
                var offset = 1
                if let sign = cursor.peek(offset), sign == .plus || sign == .minus { offset += 1 }
                if let d = cursor.peek(offset), d.isDigit {
                    cursor.advance(offset)
                    while let u = cursor.peek(), u.isDigit || u == .underscore { cursor.advance() }
                }
            }
            if cursor.peek()?.isLetter(in: "j") == true { cursor.advance() }
        }

        // MARK: Strings

        struct StringPrefix {
            let length: Int
            let interpolated: Bool
        }

        /// Every legal prefix, in lowercase and in both orders: raw, bytes, unicode, f-strings and t-strings.
        static let prefixes: Set<String> = ["r", "b", "u", "f", "t", "br", "rb", "fr", "rf", "tr", "rt"]

        /// The prefix of the string literal that starts at the cursor, or `nil` when none does.
        func stringPrefix() -> StringPrefix? {
            var length = 0
            while length < 2, cursor.peek(length)?.isASCIILetter == true { length += 1 }
            guard let quote = cursor.peek(length), quote == .doubleQuote || quote == .singleQuote else { return nil }
            let letters = String(decoding: cursor.units[cursor.index..<cursor.index + length], as: UTF16.self).lowercased()
            guard letters.isEmpty || Self.prefixes.contains(letters) else { return nil }
            return StringPrefix(length: length, interpolated: letters.contains("f") || letters.contains("t"))
        }

        mutating func lexString(prefix: StringPrefix, from start: SourceCursor.Mark) {
            cursor.advance(prefix.length)
            let quote = cursor.units[cursor.index]
            let triple = cursor.peek(1) == quote && cursor.peek(2) == quote
            cursor.advance(triple ? 3 : 1)

            if prefix.interpolated {
                lexInterpolated(
                    quote: quote, triple: triple, from: start
                )
                return
            }
            scanPlainBody(quote: quote, triple: triple)
            emit(.string, from: start)
        }

        mutating func scanPlainBody(quote: UInt16, triple: Bool) {
            while cursor.index < cursor.units.count {
                let c = cursor.units[cursor.index]
                if c == .backslash {
                    cursor.advance(min(2, cursor.units.count - cursor.index))
                    continue
                }
                if c == quote {
                    if !triple {
                        cursor.advance()
                        return
                    }
                    if cursor.peek(1) == quote, cursor.peek(2) == quote {
                        cursor.advance(3)
                        return
                    }
                }
                if c == .lineFeed && !triple { return }
                cursor.advance()
            }
        }

        /// Lexes an f-string or t-string as alternating string pieces and ordinary tokens for each
        /// replacement field, so names inside `{...}` are highlighted and linkable. Nested quotes of the
        /// same kind inside a field are accepted, as Python 3.12 allows.
        mutating func lexInterpolated(
            quote: UInt16, triple: Bool, from start: SourceCursor.Mark
        ) {
            var pieceStart = start
            var specDepth = 0

            func closePiece(_ state: inout LexerState) {
                state.emit(.string, from: pieceStart, interpolated: true)
            }

            while cursor.index < cursor.units.count {
                let c = cursor.units[cursor.index]
                if c == .backslash {
                    cursor.advance(min(2, cursor.units.count - cursor.index))
                    continue
                }
                if specDepth == 0 && c == quote {
                    if !triple {
                        cursor.advance()
                        closePiece(&self)
                        return
                    }
                    if cursor.peek(1) == quote, cursor.peek(2) == quote {
                        cursor.advance(3)
                        closePiece(&self)
                        return
                    }
                }
                if c == .lineFeed && !triple {
                    closePiece(&self)
                    return
                }
                if c == .openBrace { // {
                    if specDepth == 0, cursor.peek(1) == .openBrace {
                        cursor.advance(2)
                        continue
                    }
                    cursor.advance()
                    closePiece(&self)
                    let exprStart = cursor.index
                    let exprEnd = findExpressionEnd(from: exprStart, quote: quote, triple: triple)
                    let savedDepth = bracketDepth
                    let savedPending = pendingLineStart
                    bracketDepth = 1
                    pendingLineStart = false
                    run(until: exprEnd)
                    bracketDepth = savedDepth
                    pendingLineStart = savedPending
                    pieceStart = cursor.mark
                    // `!r`, `!s` and `!a` conversions and `:spec` live in the next string piece.
                    if cursor.index < cursor.units.count, cursor.units[cursor.index] == .colon {
                        specDepth += 1
                        cursor.advance()
                    }
                    continue
                }
                if c == .closeBrace { // }
                    if specDepth > 0 {
                        specDepth -= 1
                    }
                    cursor.advance()
                    continue
                }
                cursor.advance()
            }
            closePiece(&self)
        }

        /// Finds where a replacement field's expression ends: at a `}`, a `!` conversion or a `:` format
        /// spec outside any nested bracket or string. Never reads past a newline in a single-line string.
        func findExpressionEnd(from begin: Int, quote: UInt16, triple: Bool) -> Int {
            var i = begin
            var depth = 0
            while i < cursor.units.count {
                let c = cursor.units[i]
                if c == .lineFeed && !triple { return i }
                if c == .doubleQuote || c == .singleQuote {
                    i = skipNestedString(from: i)
                    continue
                }
                switch c {
                case .openParenthesis, .openBracket, .openBrace: depth += 1
                case .closeParenthesis, .closeBracket: depth = max(0, depth - 1)
                case .closeBrace:
                    if depth == 0 { return i }
                    depth -= 1
                case .exclamation:
                    if depth == 0, !(i + 1 < cursor.units.count && cursor.units[i + 1] == .equals) { return i }
                case .colon:
                    if depth == 0 { return i }
                default: break
                }
                i += 1
            }
            return cursor.units.count
        }

        func skipNestedString(from begin: Int) -> Int {
            let q = cursor.units[begin]
            var i = begin
            let triple = begin + 2 < cursor.units.count && cursor.units[begin + 1] == q && cursor.units[begin + 2] == q
            i += triple ? 3 : 1
            while i < cursor.units.count {
                let c = cursor.units[i]
                if c == .backslash {
                    i += 2
                    continue
                }
                if c == q {
                    if !triple { return i + 1 }
                    if i + 2 < cursor.units.count, cursor.units[i + 1] == q, cursor.units[i + 2] == q { return i + 3 }
                }
                if c == .lineFeed && !triple { return i }
                i += 1
            }
            return cursor.units.count
        }

        // MARK: Soft keywords

        /// `match`, `case` and `type` are keywords only when the logical line has the right shape.
        func classifySoftKeywords() -> [PythonToken] {
            var result = tokens
            var lineStartIndex = 0
            while lineStartIndex < result.count {
                var lineEnd = lineStartIndex
                while lineEnd < result.count && result[lineEnd].kind != .newline { lineEnd += 1 }
                if let first = result[lineStartIndex..<lineEnd].firstIndex(where: { $0.isLineStart }),
                   result[first].kind == .identifier, softKeywords.contains(result[first].text) {
                    let rest = Array(result[(first + 1)..<lineEnd].filter { $0.kind != .comment })
                    if let kind = softKeywordKind(result[first].text, rest: rest) {
                        let t = result[first]
                        result[first] = PythonToken(
                            kind: kind, range: t.range, text: t.text, isLineStart: t.isLineStart, indent: t.indent,
                            isInterpolated: t.isInterpolated
                        )
                    }
                }
                lineStartIndex = lineEnd + 1
            }
            return result
        }

        func softKeywordKind(_ word: String, rest: [PythonToken]) -> PythonToken.Kind? {
            guard let next = rest.first else { return nil }
            let blockers: Set<String> = ["=", ".", ",", ")", "]", ":", ":=", "+=", "-=", "*=", "/=", "|=", "&="]
            switch word {
            case "match", "case":
                if next.kind == .punctuation && blockers.contains(next.text) { return nil }
                guard topLevelColon(in: rest) else { return nil }
                return .controlKeyword
            case "type":
                guard next.kind == .identifier, rest.count >= 2 else { return nil }
                let after = rest[1]
                if after.kind == .punctuation && (after.text == "=" || after.text == "[") { return .keyword }
                return nil
            default:
                return nil
            }
        }

        func topLevelColon(in tokens: [PythonToken]) -> Bool {
            var depth = 0
            for token in tokens where token.kind == .punctuation {
                switch token.text {
                case "(", "[", "{": depth += 1
                case ")", "]", "}": depth = max(0, depth - 1)
                case ":": if depth == 0 { return true }
                default: break
                }
            }
            return false
        }
    }
}
