import Foundation

/// Splits Elixir source and its templates into tokens. Code can stand in strings, and strings in that code, so the lexer
/// remembers what it came out of instead of calling itself. Unfinished literals end with the file.
struct ElixirLexer {
    static let keywords: Set<String> = [
        "after", "and", "catch", "do", "else", "end", "false", "fn", "in", "nil", "not", "or", "rescue", "true", "when",
    ]
    /// Longer operators come before those they start with.
    private static let operators: [[UInt16]] = [
        "<<<", ">>>", "|||", "&&&", "^^^", "~~~", "===", "!==", "<~>", "<|>", "~>>", "<<~", "+++", "---", "...", "|>", "<>", "~>",
        "<~", "++", "--", "||", "&&", "==", "!=", "=~", "<=", ">=", "->", "<-", "=>", "::", "\\\\", "..", "//", "<<", ">>", "**",
    ].map { Array($0.utf16) }
    /// A line that starts with one of these goes on with the expression before it.
    private static let continuations: Set<String> = [
        "|>", "<>", "~>", "++", "--", "|||", "&&&", "||", "&&", "==", "!=", "=~", "===", "!==", "<=", ">=", "<", ">", "->", "<-", "=>",
        "::", "\\\\", "..", "=", "|", "*", "/", ".", "and", "or", "in", "when", ",", ")", "]", "}", ">>", "<~>", "<|>", "~>>", "<<~",
        "<<<", ">>>", "<~", "**", "^^^", "//",
    ]
    /// Punctuation that can end an expression.
    private static let ends: Set<String> = [")", "]", "}", ">>", "...", ".."]

    /// What the lexer is in, and how that ends.
    private enum Mode {
        case code(end: UInt16?, depth: Int)
        case text(end: [UInt16], isHeredoc: Bool, interpolates: Bool, isSigil: Bool)
        /// HTML with code. `end` is `nil` for a file. `wasInTag` is what to go back to, when code in a tag has a template.
        case template(end: [UInt16]?, isHeredoc: Bool, wasInTag: Bool)
    }

    private var cursor: SourceCursor
    private var modes: [Mode]
    private var tokens: [ElixirToken] = []
    private var hasSpace = true
    private var isInTag = false
    /// The element whose text is not HTML: `script` or `style`.
    private var rawElement: String?
    /// Whether the template language gives braces a meaning. EEx does not.
    private let readsBraces: Bool

    static func tokenize(_ source: String, isTemplate: Bool = false, readsBraces: Bool = true) -> [ElixirToken] {
        let mode = isTemplate ? Mode.template(end: nil, isHeredoc: false, wasInTag: false) : .code(end: nil, depth: 0)
        var lexer = ElixirLexer(cursor: SourceCursor(source), modes: [mode], readsBraces: readsBraces)
        lexer.run()
        return withoutInnerLineEnds(lexer.tokens)
    }

    private init(cursor: SourceCursor, modes: [Mode], readsBraces: Bool) {
        self.cursor = cursor
        self.modes = modes
        self.readsBraces = readsBraces
    }

    /// Drops the line ends inside expressions.
    private static func withoutInnerLineEnds(_ tokens: [ElixirToken]) -> [ElixirToken] {
        var result: [ElixirToken] = []
        result.reserveCapacity(tokens.count)
        var last: ElixirToken?
        var pending: ElixirToken?
        for token in tokens {
            if token.kind == .comment {
                result.append(token)
                continue
            }
            if token.kind == .lineEnd {
                pending = pending ?? token
                continue
            }
            if let lineEnd = pending {
                let goesOn = (token.kind == .punctuation || token.kind == .keyword) && continuations.contains(token.text)
                let ended = switch last?.kind {
                case nil, .key?: false
                case .punctuation?: ends.contains(last?.text ?? "")
                case .keyword?: !["and", "or", "not", "in", "when"].contains(last?.text ?? "")
                default: true
                }
                if ended, !goesOn { result.append(lineEnd) }
                pending = nil
            }
            result.append(token)
            last = token
        }
        return result
    }

    private mutating func run() {
        while !cursor.isAtEnd {
            switch modes[modes.count - 1] {
            case .code(let end, let depth): readCode(end: end, depth: depth)
            case .text(let end, let isHeredoc, let interpolates, let isSigil):
                readText(end: end, isHeredoc: isHeredoc, interpolates: interpolates, isSigil: isSigil)
            case .template(let end, let isHeredoc, let wasInTag): readTemplate(end: end, isHeredoc: isHeredoc, wasInTag: wasInTag)
            }
        }
    }

    // MARK: - Recording

    private mutating func add(_ kind: ElixirToken.Kind, from start: SourceCursor.Mark, text: String? = nil) {
        let range = cursor.range(from: start)
        guard range.length > 0 else { return }
        tokens.append(ElixirToken(kind: kind, range: range, text: text ?? cursor.text(from: start.index), hasSpaceBefore: hasSpace))
        hasSpace = false
    }

    private mutating func addPunctuation(_ length: Int) {
        let start = cursor.mark
        cursor.advance(length)
        add(.punctuation, from: start)
    }

    private mutating func addLineEnd() {
        tokens.append(ElixirToken(kind: .lineEnd, range: cursor.range(from: cursor.mark), text: "\n", hasSpaceBefore: true))
    }

    private func isAt(_ units: [UInt16]) -> Bool {
        units.indices.allSatisfy { cursor.peek($0) == units[$0] }
    }

    // MARK: - Code

    private mutating func readCode(end: UInt16?, depth: Int) {
        guard let unit = cursor.peek() else { return }
        switch unit {
        case .lineFeed:
            addLineEnd()
            cursor.advance()
            hasSpace = true
        case .space, .tab, .carriageReturn, .formFeed:
            cursor.advance()
            hasSpace = true
        case .percent where end == .percent && cursor.peek(1) == .greaterThan:
            modes.removeLast()
            addLineEnd()
            let start = cursor.mark
            cursor.advance(2)
            add(.tag, from: start)
            addLineEnd()
        case .hash:
            let start = cursor.mark
            let isInTemplate = end == .percent
            while let unit = cursor.peek(), unit != .lineFeed, !(isInTemplate && cursor.isAt(.percent, .greaterThan)) { cursor.advance() }
            add(.comment, from: start)
        case .doubleQuote, .singleQuote:
            startString(quote: unit, interpolates: true)
        case .openBrace:
            modes[modes.count - 1] = .code(end: end, depth: depth + 1)
            addPunctuation(1)
        case .closeBrace:
            if depth > 0 {
                modes[modes.count - 1] = .code(end: end, depth: depth - 1)
            } else if end == .closeBrace {
                modes.removeLast()
            }
            addPunctuation(1)
        case .at where cursor.peek(1).map(Self.isNameStart) == true:
            let start = cursor.mark
            cursor.advance()
            readName()
            add(.attribute, from: start)
        case .colon where cursor.peek(1) != .colon:
            readAtom()
        case .ascii("?") where cursor.peek(1) != nil && cursor.peek(1) != .lineFeed:
            let start = cursor.mark
            cursor.advance(cursor.peek(1) == .backslash ? 3 : 2)
            add(.number, from: start)
        case .ascii("~") where cursor.peek(1)?.isASCIILetter == true:
            readSigil()
        case _ where unit.isDigit:
            readNumber()
        case _ where Self.isNameStart(unit):
            readWord()
        default:
            addPunctuation(Self.operators.first(where: isAt)?.count ?? 1)
        }
    }

    static func isNameStart(_ unit: UInt16) -> Bool { unit.isASCIILetter || unit == .underscore || unit > 0x7F }

    private static func isNamePart(_ unit: UInt16) -> Bool { isNameStart(unit) || unit.isDigit }

    /// A name with the `?` or `!` that can end it.
    private mutating func readName() {
        cursor.advance(while: Self.isNamePart)
        if let unit = cursor.peek(), unit == .ascii("?") || (unit == .exclamation && cursor.peek(1) != .equals) { cursor.advance() }
    }

    /// Whether a colon makes what was just read a key. `a ? b :c` does not exist in Elixir, and `a::b` is no key.
    private var isKey: Bool {
        guard cursor.peek() == .colon, let next = cursor.peek(1) else { return cursor.peek() == .colon }
        return next.isBlank || next == .lineFeed || next == .carriageReturn
    }

    private mutating func addKey(from start: SourceCursor.Mark, text: String? = nil) {
        add(.key, from: start, text: text)
        cursor.advance()
    }

    private mutating func readWord() {
        let start = cursor.mark
        let isAlias = cursor.peek().map { $0 >= 0x41 && $0 <= 0x5A } == true
        readName()
        if isKey { return addKey(from: start) }
        guard isAlias else {
            let isMember = tokens.last?.text == "." && tokens.last?.kind == .punctuation && !hasSpace
            add(!isMember && Self.keywords.contains(cursor.text(from: start.index)) ? .keyword : .identifier, from: start)
            return
        }
        while cursor.peek() == .dot, let next = cursor.peek(1), next >= 0x41, next <= 0x5A {
            cursor.advance()
            cursor.advance(while: Self.isNamePart)
        }
        add(.alias, from: start)
    }

    private mutating func readAtom() {
        let start = cursor.mark
        cursor.advance()
        guard let unit = cursor.peek() else { return add(.punctuation, from: start) }
        if unit == .doubleQuote || unit == .singleQuote {
            cursor.advance()
            while let next = cursor.peek(), next != unit, next != .lineFeed { cursor.advance(next == .backslash ? 2 : 1) }
            cursor.advance()
            let text = cursor.text(from: start.index)
            add(.atom, from: start, text: String(text.dropFirst(2).dropLast()))
        } else if Self.isNameStart(unit) {
            readName()
            while cursor.peek() == .at { readName(after: 1) }
            add(.atom, from: start, text: String(cursor.text(from: start.index).dropFirst()))
        } else {
            let length = Self.operators.first(where: isAt)?.count
                ?? ([UInt16.plus, .minus, .asterisk, .slash, .lessThan, .greaterThan, .equals, .exclamation, .dot, .pipe, .caret].contains(unit) ? 1 : 0)
            cursor.advance(length)
            add(length > 0 ? .atom : .punctuation, from: start, text: length > 0 ? String(cursor.text(from: start.index).dropFirst()) : nil)
        }
    }

    private mutating func readName(after length: Int) {
        cursor.advance(length)
        readName()
    }

    private mutating func readNumber() {
        let start = cursor.mark
        cursor.advance { Self.isNamePart($0) }
        if cursor.peek() == .dot, cursor.peek(1)?.isDigit == true {
            cursor.advance()
            while let unit = cursor.peek(), Self.isNamePart(unit) {
                cursor.advance()
                if unit.isLetter(in: "e"), let sign = cursor.peek(), sign == .minus || sign == .plus { cursor.advance() }
            }
        }
        add(.number, from: start)
    }

    // MARK: - Strings and sigils

    private mutating func startString(quote: UInt16, interpolates: Bool) {
        let start = cursor.mark
        let isHeredoc = cursor.isAt(quote, quote, quote)
        cursor.advance(isHeredoc ? 3 : 1)
        let end = [UInt16](repeating: quote, count: isHeredoc ? 3 : 1)
        modes.append(.text(end: end, isHeredoc: isHeredoc, interpolates: interpolates, isSigil: false))
        readText(end: end, isHeredoc: isHeredoc, interpolates: interpolates, isSigil: false, from: start)
    }

    private mutating func readSigil() {
        let start = cursor.mark
        cursor.advance()
        let isUppercase = cursor.peek().map { $0 >= 0x41 && $0 <= 0x5A } == true
        let name = cursor.index
        cursor.advance { isUppercase ? Self.isNamePart($0) : $0.isASCIILetter }
        let isTemplate = ["H", "LVN"].contains(cursor.text(from: name))
        guard let open = cursor.peek() else { return add(.punctuation, from: start) }
        let pairs: [UInt16: UInt16] = [
            .openParenthesis: .closeParenthesis, .openBracket: .closeBracket, .openBrace: .closeBrace, .lessThan: .greaterThan,
            .slash: .slash, .pipe: .pipe, .doubleQuote: .doubleQuote, .singleQuote: .singleQuote,
        ]
        guard let close = pairs[open] else { return add(.punctuation, from: start) }
        let isHeredoc = (open == .doubleQuote || open == .singleQuote) && cursor.isAt(open, open, open)
        cursor.advance(isHeredoc ? 3 : 1)
        let end = [UInt16](repeating: close, count: isHeredoc ? 3 : 1)
        if isTemplate {
            add(.templateStart, from: start)
            modes.append(.template(end: end, isHeredoc: isHeredoc, wasInTag: isInTag))
            isInTag = false
        } else {
            modes.append(.text(end: end, isHeredoc: isHeredoc, interpolates: !isUppercase, isSigil: true))
            readText(end: end, isHeredoc: isHeredoc, interpolates: !isUppercase, isSigil: true, from: start)
        }
    }

    /// Whether the literal ends at the cursor. A heredoc ends on a line of its own.
    private func isAtEnd(_ end: [UInt16], isHeredoc: Bool) -> Bool {
        guard isAt(end) else { return false }
        guard isHeredoc else { return true }
        var index = cursor.index - 1
        while index >= 0, cursor.units[index].isBlank { index -= 1 }
        return index < 0 || cursor.units[index] == .lineFeed
    }

    /// - Parameter opening: Where the literal starts, when this is its first part.
    private mutating func readText(
        end: [UInt16], isHeredoc: Bool, interpolates: Bool, isSigil: Bool, from opening: SourceCursor.Mark? = nil
    ) {
        let start = opening ?? cursor.mark
        while let unit = cursor.peek() {
            if isAtEnd(end, isHeredoc: isHeredoc) {
                cursor.advance(end.count)
                if isSigil { cursor.advance { $0.isASCIILetter } }
                modes.removeLast()
                // `"name": value` is a key.
                if opening != nil, !isSigil, !isHeredoc, isKey {
                    return addKey(from: start, text: String(cursor.text(from: start.index).dropFirst().dropLast()))
                }
                return add(opening == nil ? .stringPart : .string, from: start)
            }
            if interpolates, unit == .hash, cursor.peek(1) == .openBrace {
                add(.stringPart, from: start)
                addPunctuation(2)
                modes.append(.code(end: .closeBrace, depth: 0))
                return
            }
            // In a sigil without interpolation a backslash still protects the character that would end it.
            cursor.advance(unit == .backslash && !(isHeredoc && !interpolates) ? 2 : 1)
        }
        add(.stringPart, from: start)
    }

    // MARK: - Templates

    private mutating func readTemplate(end: [UInt16]?, isHeredoc: Bool, wasInTag: Bool) {
        if let end, isAtEnd(end, isHeredoc: isHeredoc) {
            let start = cursor.mark
            cursor.advance(end.count)
            cursor.advance { $0.isASCIILetter }
            modes.removeLast()
            isInTag = wasInTag
            add(.templateEnd, from: start)
            return
        }
        guard let unit = cursor.peek() else { return }
        hasSpace = true
        if unit == .lessThan, cursor.peek(1) == .percent {
            readCodeTag()
        } else if cursor.isAt(.lessThan, .exclamation, .minus, .minus) {
            readComment(until: "-->")
        } else if readsBraces, rawElement == nil, unit == .openBrace {
            addPunctuation(1)
            modes.append(.code(end: .closeBrace, depth: 0))
        } else if unit == .lessThan {
            readTag()
        } else if isInTag {
            readTagPart(unit)
        } else {
            cursor.advance()
        }
    }

    private mutating func readComment(until end: String) {
        let start = cursor.mark
        let units = Array(end.utf16)
        while !cursor.isAtEnd, !isAt(units) { cursor.advance() }
        cursor.advance(units.count)
        add(.comment, from: start)
    }

    /// `<%= code %>`, and the comments `<%# … %>` and `<%!-- … --%>`.
    private mutating func readCodeTag() {
        if cursor.peek(2) == .hash { return readComment(until: "%>") }
        if cursor.peek(2) == .exclamation { return readComment(until: "--%>") }
        let start = cursor.mark
        if cursor.peek(2) == .percent {
            cursor.advance(3)
            return
        }
        addLineEnd()
        cursor.advance(2)
        while let unit = cursor.peek(), unit == .equals || unit == .slash || unit == .pipe { cursor.advance() }
        add(.tag, from: start)
        // Code goes on in later tags, so the ones that hold it are only the ends of lines.
        addLineEnd()
        modes.append(.code(end: .percent, depth: 0))
    }

    /// The start of a tag. A name that starts with a dot or a capital is a function component.
    private mutating func readTag() {
        let start = cursor.mark
        cursor.advance()
        let isClosing = cursor.peek() == .slash
        if isClosing { cursor.advance() }
        guard let first = cursor.peek(), first.isASCIILetter || first == .dot || first == .colon || first == .exclamation else { return }
        addLineEnd()
        isInTag = true
        let isUppercase = first >= 0x41 && first <= 0x5A
        guard first == .dot || isUppercase else {
            let name = cursor.index
            cursor.advance { Self.isNamePart($0) || $0 == .minus || $0 == .colon || $0 == .exclamation }
            let element = cursor.text(from: name).lowercased()
            if ["script", "style"].contains(element) { rawElement = isClosing ? nil : element }
            add(.tag, from: start)
            return
        }
        add(.tag, from: start)
        if isUppercase {
            let module = cursor.mark
            cursor.advance(while: Self.isNamePart)
            while cursor.peek() == .dot, let next = cursor.peek(1), next >= 0x41, next <= 0x5A {
                cursor.advance()
                cursor.advance(while: Self.isNamePart)
            }
            add(.alias, from: module)
        }
        guard cursor.peek() == .dot else { return }
        if isUppercase { addPunctuation(1) } else { cursor.advance() }
        let name = cursor.mark
        readName()
        add(.component, from: name)
    }

    private mutating func readTagPart(_ unit: UInt16) {
        let start = cursor.mark
        switch unit {
        case .greaterThan:
            cursor.advance()
            add(.tag, from: start)
            isInTag = false
            addLineEnd()
        case .slash where cursor.peek(1) == .greaterThan:
            cursor.advance(2)
            add(.tag, from: start)
            isInTag = false
            rawElement = nil
            addLineEnd()
        case .doubleQuote, .singleQuote:
            cursor.advance()
            while let next = cursor.peek(), next != unit, !cursor.isAt(.lessThan, .percent) { cursor.advance() }
            let isWhole = cursor.peek() == unit
            if isWhole { cursor.advance() }
            add(isWhole ? .string : .stringPart, from: start)
        case _ where Self.isNameStart(unit) || unit == .colon || unit == .at:
            cursor.advance { Self.isNamePart($0) || $0 == .minus || $0 == .colon || $0 == .dot || $0 == .at }
            add(.tagAttribute, from: start)
        default:
            cursor.advance()
        }
    }
}
