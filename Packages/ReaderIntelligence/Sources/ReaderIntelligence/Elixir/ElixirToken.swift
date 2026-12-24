import Foundation

/// A token of Elixir source, or of a template with Elixir in it.
struct ElixirToken: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// `do`, `end`, `fn`, `when` and the operators and values that are words. Everything else that looks like a keyword,
        /// such as `def` and `if`, is a macro and thus an identifier.
        case keyword
        case identifier
        /// A module's name with all its parts: `MyApp.Orders`.
        case alias
        /// `:name`, without its colon in `text`.
        case atom
        /// `name:` in front of a value.
        case key
        /// `@name`, with its sign.
        case attribute
        /// A string, charlist or sigil that is written out whole.
        case string
        /// What is left of one around the code in it.
        case stringPart
        case number
        case comment
        case punctuation
        /// The end of a line that ends an expression.
        case lineEnd
        /// The name of a function component after `<.` or `<MyApp.Layouts.` in a template.
        case component
        /// The tags of a template, and the names of their attributes.
        case tag
        case tagAttribute
        /// Where a template in the code, such as `~H"""`, starts and ends.
        case templateStart
        case templateEnd
    }

    let kind: Kind
    let range: SourceRange
    let text: String
    /// Whether a blank or line break comes before it, which tells `f [x]` from `f[x]`.
    let hasSpaceBefore: Bool

    /// The contents of a literal, without quotes, sigil and modifiers.
    var contents: String {
        guard kind == .string else { return text }
        var body = text[...]
        if body.hasPrefix("~") { body = body.dropFirst().drop { $0.isLetter || $0.isNumber } }
        while let last = body.last, last.isLetter, text.hasPrefix("~") { body = body.dropLast() }
        let quotes = body.hasPrefix("\"\"\"") || body.hasPrefix("'''") ? 3 : 1
        guard body.count >= quotes * 2 else { return "" }
        return String(body.dropFirst(quotes).dropLast(quotes))
    }

    /// The text of a heredoc without the indentation that its lines share.
    var documentation: String {
        let lines = contents.split(separator: "\n", omittingEmptySubsequences: false)
        let indents = lines.filter { !$0.allSatisfy(\.isWhitespace) }.map { $0.prefix { $0 == " " }.count }
        let indent = indents.min() ?? 0
        return lines.map { $0.dropFirst(min(indent, $0.prefix { $0 == " " }.count)) }.joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The tokens of a file without its comments, with the end of each bracket and block.
struct ElixirTokens: Sendable {
    let tokens: [ElixirToken]
    private let partners: [Int?]
    /// The templates in the code, by the tokens in them.
    let templates: [Range<Int>]

    private static let closing: [String: String] = [
        ")": "(", "]": "[", "}": "{", ">>": "<<", "end": "do",
    ]
    private static let opening: Set<String> = ["(", "[", "{", "<<", "#{", "do", "fn"]

    init(_ tokens: [ElixirToken]) {
        self.tokens = tokens
        var partners = [Int?](repeating: nil, count: tokens.count)
        var open: [(text: String, index: Int)] = []
        for (index, token) in tokens.enumerated() where token.kind == .punctuation || token.kind == .keyword {
            if Self.opening.contains(token.text) {
                // `#{` ends with a brace and `fn` with `end`, like the others of their kind.
                open.append((token.text == "#{" ? "{" : token.text == "fn" ? "do" : token.text, index))
            } else if let opening = Self.closing[token.text], let position = open.lastIndex(where: { $0.text == opening }) {
                // What nobody closed ends with what is around it, so one mistake stays local.
                partners[open[position].index] = index
                partners[index] = open[position].index
                open.removeSubrange(position...)
            }
        }
        self.partners = partners

        var starts: [Int] = []
        templates = tokens.indices.compactMap { index in
            if tokens[index].kind == .templateStart { starts.append(index) }
            return tokens[index].kind == .templateEnd ? starts.popLast().map { $0..<index } : nil
        }
    }

    var count: Int { tokens.count }
    subscript(index: Int) -> ElixirToken { tokens[index] }

    func kind(_ index: Int) -> ElixirToken.Kind? { tokens.indices.contains(index) ? tokens[index].kind : nil }
    func text(_ index: Int) -> String { tokens.indices.contains(index) ? tokens[index].text : "" }

    /// Whether the token is this punctuation or keyword, and not a name or string that looks like it.
    func isAt(_ index: Int, _ text: String) -> Bool {
        guard tokens.indices.contains(index), tokens[index].text == text else { return false }
        return tokens[index].kind == .punctuation || tokens[index].kind == .keyword
    }

    /// Whether an opening parenthesis follows with no space, which makes the token before it a call.
    func hasArguments(_ index: Int) -> Bool { isAt(index + 1, "(") && !tokens[index + 1].hasSpaceBefore }

    func isLineEnd(_ index: Int) -> Bool { kind(index) == .lineEnd || isAt(index, ";") }

    func isOpening(_ index: Int) -> Bool {
        guard let kind = kind(index), kind == .punctuation || kind == .keyword else { return false }
        return Self.opening.contains(tokens[index].text)
    }

    /// The end of the bracket or block at `index`, or `limit` when none is before it.
    func close(of index: Int, limit: Int) -> Int {
        guard tokens.indices.contains(index), let partner = partners[index], partner > index else { return limit }
        return min(partner, limit)
    }

    /// The first index in `range` outside any bracket and block opened within it whose token matches.
    func firstIndex(in range: Range<Int>, where matches: (Int) -> Bool) -> Int? {
        var index = range.lowerBound
        while index < range.upperBound {
            if matches(index) { return index }
            index = isOpening(index) ? close(of: index, limit: range.upperBound) + 1 : index + 1
        }
        return nil
    }

    func split(_ range: Range<Int>, where isSeparator: (Int) -> Bool) -> [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = range.lowerBound
        while start < range.upperBound {
            let end = firstIndex(in: start..<range.upperBound, where: isSeparator) ?? range.upperBound
            let part = trimmed(start..<end)
            if !part.isEmpty { parts.append(part) }
            start = end + 1
        }
        return parts
    }

    func arguments(_ range: Range<Int>) -> [Range<Int>] { split(range) { isAt($0, ",") } }
    func statements(_ range: Range<Int>) -> [Range<Int>] { split(range, where: isLineEnd) }

    /// A range without the line ends around it.
    func trimmed(_ range: Range<Int>) -> Range<Int> {
        var (start, end) = (range.lowerBound, range.upperBound)
        while start < end, isLineEnd(start) { start += 1 }
        while end > start, isLineEnd(end - 1) { end -= 1 }
        return start..<end
    }

    /// The offset where the token at `index` starts, or where the last one ends for an index past it.
    func offset(_ index: Int) -> Int {
        tokens.indices.contains(index) ? tokens[index].range.offset : tokens.last?.range.end ?? 0
    }
}
