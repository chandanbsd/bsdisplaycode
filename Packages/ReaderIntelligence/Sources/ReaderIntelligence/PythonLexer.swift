import Foundation

/// Token emitted by `PythonLexer` using UTF-16 code unit offsets matching `NSString` and `UITextView`.
public struct PythonToken: Hashable, Sendable {
    public enum Kind: String, Hashable, Sendable {
        case keyword
        case controlKeyword
        case string
        case number
        case comment
        case identifier
        case punctuation
        /// End of a logical line. Newlines inside brackets or after a backslash are not tokens.
        case newline
    }

    public let kind: Kind
    public let offset: Int
    public let length: Int
    public let line: Int
    public let column: Int
    public let text: String
    /// True for the first token of a logical line (comments never start one).
    public let isLineStart: Bool
    /// Width of the leading whitespace of the logical line, with tabs advancing to multiples of 8.
    /// Meaningful only when `isLineStart` is true.
    public let indent: Int
    /// True for the pieces of an f-string or t-string, so a docstring is never mistaken for one.
    public let isInterpolated: Bool
}

/// Zero-dependency Python lexer. It is total: any input, including malformed or truncated source,
/// produces tokens and ends. It never runs or imports the code it reads.
///
/// Logical lines follow Python's rules, so a signature or call that spans several physical lines is
/// one run of tokens ending in a single `.newline`. The lexer reports each logical line's indentation
/// so the indexer can find scopes without tracking `INDENT` and `DEDENT` tokens.
public enum PythonLexer {
    public static let controlKeywords: Set<String> = [
        "if", "elif", "else", "for", "while", "try", "except", "finally", "with", "return",
        "break", "continue", "raise", "yield", "await", "assert", "pass", "match", "case",
    ]

    public static let keywords: Set<String> = [
        "False", "None", "True", "and", "as", "async", "class", "def", "del", "from", "global",
        "import", "in", "is", "lambda", "nonlocal", "not", "or", "self", "cls", "type",
    ]

    /// Words that are keywords only in some positions: `match`, `case` and `type` are ordinary names
    /// everywhere else, so the lexer reports them as identifiers unless the line shape says otherwise.
    static let softKeywords: Set<String> = ["match", "case", "type"]

    public static func tokenize(_ source: String) -> [PythonToken] {
        var state = LexerState(chars: Array(source.utf16))
        state.run(until: state.count)
        return state.classifySoftKeywords()
    }

    // MARK: - Implementation

    private struct LexerState {
        let chars: [UInt16]
        let count: Int
        var index = 0
        var line = 1
        var column = 1
        var bracketDepth = 0
        var pendingLineStart = true
        var currentIndent = 0
        var measuringIndent = true
        var tokens: [PythonToken] = []

        init(chars: [UInt16]) {
            self.chars = chars
            self.count = chars.count
        }

        // MARK: Character helpers

        func isIdentStart(_ u: UInt16) -> Bool {
            (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F || u >= 0x80
        }

        func isIdentContinue(_ u: UInt16) -> Bool {
            isIdentStart(u) || (u >= 0x30 && u <= 0x39)
        }

        func isDigit(_ u: UInt16) -> Bool { u >= 0x30 && u <= 0x39 }

        func slice(_ start: Int, _ end: Int) -> String {
            String(decoding: chars[start..<end], as: UTF16.self)
        }

        func peek(_ offset: Int = 0) -> UInt16? {
            let i = index + offset
            return i >= 0 && i < count ? chars[i] : nil
        }

        mutating func advance(_ n: Int = 1) {
            var remaining = n
            while remaining > 0 && index < count {
                if chars[index] == 0x0A {
                    line += 1
                    column = 1
                } else {
                    column += 1
                }
                index += 1
                remaining -= 1
            }
        }

        mutating func emit(
            _ kind: PythonToken.Kind,
            start: Int,
            startLine: Int,
            startColumn: Int,
            interpolated: Bool = false
        ) {
            guard index > start || kind == .newline else { return }
            var isStart = false
            if kind != .comment && kind != .newline && pendingLineStart && bracketDepth == 0 {
                isStart = true
                pendingLineStart = false
            }
            tokens.append(PythonToken(
                kind: kind, offset: start, length: index - start, line: startLine, column: startColumn,
                text: slice(start, index), isLineStart: isStart, indent: isStart ? currentIndent : 0,
                isInterpolated: interpolated
            ))
        }

        // MARK: Main loop

        mutating func run(until end: Int) {
            while index < end {
                let start = index
                let startLine = line
                let startColumn = column
                let u = chars[index]

                // Indentation accumulates only before the first token of a physical line.
                if u == 0x20 {
                    if measuringIndent { currentIndent += 1 }
                    advance()
                    continue
                }
                if u == 0x09 {
                    if measuringIndent { currentIndent = (currentIndent / 8 + 1) * 8 }
                    advance()
                    continue
                }
                if u == 0x0C {
                    if measuringIndent { currentIndent = 0 }
                    advance()
                    continue
                }
                if u == 0x0D {
                    advance()
                    continue
                }

                if u == 0x5C, let n = peek(1), n == 0x0A || n == 0x0D {
                    // Explicit line continuation joins the next physical line.
                    advance(2)
                    if n == 0x0D, peek() == 0x0A { advance() }
                    measuringIndent = false
                    continue
                }

                if u == 0x0A {
                    advance()
                    if bracketDepth == 0 {
                        if !pendingLineStart {
                            emitNewline(at: start, line: startLine, column: startColumn)
                        }
                        pendingLineStart = true
                        currentIndent = 0
                        measuringIndent = true
                    }
                    continue
                }

                measuringIndent = false

                if u == 0x23 { // '#'
                    while index < end && chars[index] != 0x0A { advance() }
                    emit(.comment, start: start, startLine: startLine, startColumn: startColumn)
                    continue
                }

                if let prefix = stringPrefix(at: index) {
                    lexString(prefix: prefix, start: start, startLine: startLine, startColumn: startColumn)
                    continue
                }

                if isDigit(u) || (u == 0x2E && (peek(1).map(isDigit) ?? false)) {
                    lexNumber()
                    emit(.number, start: start, startLine: startLine, startColumn: startColumn)
                    continue
                }

                if isIdentStart(u) {
                    while index < end && isIdentContinue(chars[index]) { advance() }
                    let word = slice(start, index)
                    let kind: PythonToken.Kind
                    if controlKeywords.contains(word) && !softKeywords.contains(word) {
                        kind = .controlKeyword
                    } else if keywords.contains(word) && !softKeywords.contains(word) {
                        kind = .keyword
                    } else {
                        kind = .identifier
                    }
                    emit(kind, start: start, startLine: startLine, startColumn: startColumn)
                    continue
                }

                switch u {
                case 0x28, 0x5B, 0x7B: // ( [ {
                    advance()
                    emit(.punctuation, start: start, startLine: startLine, startColumn: startColumn)
                    bracketDepth += 1
                case 0x29, 0x5D, 0x7D: // ) ] }
                    if bracketDepth > 0 { bracketDepth -= 1 }
                    advance()
                    emit(.punctuation, start: start, startLine: startLine, startColumn: startColumn)
                default:
                    advance(operatorLength(at: index))
                    emit(.punctuation, start: start, startLine: startLine, startColumn: startColumn)
                }
            }
        }

        mutating func emitNewline(at start: Int, line startLine: Int, column startColumn: Int) {
            tokens.append(PythonToken(
                kind: .newline, offset: start, length: 1, line: startLine, column: startColumn,
                text: "\n", isLineStart: false, indent: 0, isInterpolated: false
            ))
        }

        func operatorLength(at i: Int) -> Int {
            let a = chars[i]
            let b: UInt16? = i + 1 < count ? chars[i + 1] : nil
            let c: UInt16? = i + 2 < count ? chars[i + 2] : nil
            // `**=`, `//=`, `>>=`, `<<=`, `...`
            if let b, let c, c == 0x3D, (a == 0x2A && b == 0x2A) || (a == 0x2F && b == 0x2F)
                || (a == 0x3E && b == 0x3E) || (a == 0x3C && b == 0x3C) {
                return 3
            }
            if a == 0x2E, b == 0x2E, c == 0x2E { return 3 }
            guard let b else { return 1 }
            switch (a, b) {
            case (0x2D, 0x3E), (0x3A, 0x3D), (0x3D, 0x3D), (0x21, 0x3D), (0x3C, 0x3D), (0x3E, 0x3D),
                 (0x2B, 0x3D), (0x2D, 0x3D), (0x2A, 0x3D), (0x2F, 0x3D), (0x25, 0x3D), (0x26, 0x3D),
                 (0x7C, 0x3D), (0x5E, 0x3D), (0x40, 0x3D), (0x2A, 0x2A), (0x2F, 0x2F), (0x3C, 0x3C),
                 (0x3E, 0x3E), (0x3C, 0x3E):
                return 2
            default:
                return 1
            }
        }

        // MARK: Numbers

        mutating func lexNumber() {
            if peek() == 0x30, let n = peek(1), [0x78, 0x58, 0x6F, 0x4F, 0x62, 0x42].contains(n) {
                advance(2)
                while let u = peek(), isIdentContinue(u) { advance() }
                return
            }
            while let u = peek(), isDigit(u) || u == 0x5F { advance() }
            if peek() == 0x2E, peek(1) != 0x2E {
                advance()
                while let u = peek(), isDigit(u) || u == 0x5F { advance() }
            }
            if let e = peek(), e == 0x65 || e == 0x45 {
                var offset = 1
                if let sign = peek(offset), sign == 0x2B || sign == 0x2D { offset += 1 }
                if let d = peek(offset), isDigit(d) {
                    advance(offset)
                    while let u = peek(), isDigit(u) || u == 0x5F { advance() }
                }
            }
            if let j = peek(), j == 0x6A || j == 0x4A { advance() }
        }

        // MARK: Strings

        struct StringPrefix {
            let length: Int
            let raw: Bool
            let interpolated: Bool
        }

        /// Returns the prefix length when a string literal starts at `i`, including a bare quote.
        func stringPrefix(at i: Int) -> StringPrefix? {
            var j = i
            var raw = false
            var interpolated = false
            var letters = 0
            while j < count, letters < 3 {
                let lower = chars[j] | 0x20
                guard chars[j] >= 0x41 else { break }
                switch lower {
                case 0x72: raw = true
                case 0x66, 0x74: interpolated = true
                case 0x62, 0x75: break
                default: return nil
                }
                j += 1
                letters += 1
            }
            guard j < count, chars[j] == 0x22 || chars[j] == 0x27 else { return nil }
            guard letters <= 2 else { return nil }
            if letters == 2 {
                // Only rb, br, fr, rf, tr and rt are legal two-letter prefixes.
                let first = chars[i] | 0x20
                let second = chars[i + 1] | 0x20
                let pair = [first, second]
                let legal: [[UInt16]] = [
                    [0x72, 0x62], [0x62, 0x72], [0x66, 0x72], [0x72, 0x66], [0x74, 0x72], [0x72, 0x74],
                ]
                guard legal.contains(pair) else { return nil }
            }
            return StringPrefix(length: letters, raw: raw, interpolated: interpolated)
        }

        mutating func lexString(prefix: StringPrefix, start: Int, startLine: Int, startColumn: Int) {
            advance(prefix.length)
            let quote = chars[index]
            let triple = peek(1) == quote && peek(2) == quote
            advance(triple ? 3 : 1)

            if prefix.interpolated {
                lexInterpolated(
                    quote: quote, triple: triple, start: start, startLine: startLine, startColumn: startColumn
                )
                return
            }
            scanPlainBody(quote: quote, triple: triple)
            emit(.string, start: start, startLine: startLine, startColumn: startColumn)
        }

        mutating func scanPlainBody(quote: UInt16, triple: Bool) {
            while index < count {
                let c = chars[index]
                if c == 0x5C {
                    advance(min(2, count - index))
                    continue
                }
                if c == quote {
                    if !triple {
                        advance()
                        return
                    }
                    if peek(1) == quote, peek(2) == quote {
                        advance(3)
                        return
                    }
                }
                if c == 0x0A && !triple { return }
                advance()
            }
        }

        /// Lexes an f-string or t-string as alternating string pieces and ordinary tokens for each
        /// replacement field, so names inside `{...}` are highlighted and linkable. Nested quotes of the
        /// same kind inside a field are accepted, as Python 3.12 allows.
        mutating func lexInterpolated(
            quote: UInt16, triple: Bool, start: Int, startLine: Int, startColumn: Int
        ) {
            var pieceStart = start
            var pieceLine = startLine
            var pieceColumn = startColumn
            var specDepth = 0

            func closePiece(_ state: inout LexerState) {
                state.emit(.string, start: pieceStart, startLine: pieceLine, startColumn: pieceColumn, interpolated: true)
            }

            while index < count {
                let c = chars[index]
                if c == 0x5C {
                    advance(min(2, count - index))
                    continue
                }
                if specDepth == 0 && c == quote {
                    if !triple {
                        advance()
                        closePiece(&self)
                        return
                    }
                    if peek(1) == quote, peek(2) == quote {
                        advance(3)
                        closePiece(&self)
                        return
                    }
                }
                if c == 0x0A && !triple {
                    closePiece(&self)
                    return
                }
                if c == 0x7B { // {
                    if specDepth == 0, peek(1) == 0x7B {
                        advance(2)
                        continue
                    }
                    advance()
                    closePiece(&self)
                    let exprStart = index
                    let exprEnd = findExpressionEnd(from: exprStart, quote: quote, triple: triple)
                    let savedDepth = bracketDepth
                    let savedPending = pendingLineStart
                    bracketDepth = 1
                    pendingLineStart = false
                    run(until: exprEnd)
                    bracketDepth = savedDepth
                    pendingLineStart = savedPending
                    index = max(index, exprEnd)
                    pieceStart = index
                    pieceLine = line
                    pieceColumn = column
                    // `!r`, `!s` and `!a` conversions and `:spec` live in the next string piece.
                    if index < count, chars[index] == 0x3A {
                        specDepth += 1
                        advance()
                    }
                    continue
                }
                if c == 0x7D { // }
                    if specDepth > 0 {
                        specDepth -= 1
                    }
                    advance()
                    continue
                }
                advance()
            }
            closePiece(&self)
        }

        /// Finds where a replacement field's expression ends: at a `}`, a `!` conversion or a `:` format
        /// spec outside any nested bracket or string. Never reads past a newline in a single-line string.
        func findExpressionEnd(from begin: Int, quote: UInt16, triple: Bool) -> Int {
            var i = begin
            var depth = 0
            while i < count {
                let c = chars[i]
                if c == 0x0A && !triple { return i }
                if c == 0x22 || c == 0x27 {
                    i = skipNestedString(from: i)
                    continue
                }
                switch c {
                case 0x28, 0x5B, 0x7B: depth += 1
                case 0x29, 0x5D: depth = max(0, depth - 1)
                case 0x7D:
                    if depth == 0 { return i }
                    depth -= 1
                case 0x21:
                    if depth == 0, !(i + 1 < count && chars[i + 1] == 0x3D) { return i }
                case 0x3A:
                    if depth == 0 { return i }
                default: break
                }
                i += 1
            }
            return count
        }

        func skipNestedString(from begin: Int) -> Int {
            let q = chars[begin]
            var i = begin
            let triple = begin + 2 < count && chars[begin + 1] == q && chars[begin + 2] == q
            i += triple ? 3 : 1
            while i < count {
                let c = chars[i]
                if c == 0x5C {
                    i += 2
                    continue
                }
                if c == q {
                    if !triple { return i + 1 }
                    if i + 2 < count, chars[i + 1] == q, chars[i + 2] == q { return i + 3 }
                }
                if c == 0x0A && !triple { return i }
                i += 1
            }
            return count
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
                            kind: kind, offset: t.offset, length: t.length, line: t.line, column: t.column,
                            text: t.text, isLineStart: t.isLineStart, indent: t.indent,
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
