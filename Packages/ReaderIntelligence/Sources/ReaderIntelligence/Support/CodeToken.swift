import Foundation

/// A token of a language whose structure comes from brackets, such as Rust and Go.
struct CodeToken: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case keyword
        case controlKeyword
        case string
        case number
        case comment
        /// A comment that documents the declaration after it.
        case documentation
        case identifier
        /// A Rust lifetime or loop label, such as `'a`.
        case lifetime
        case punctuation
    }

    let kind: Kind
    let range: SourceRange
    /// As written, except that a Rust raw identifier such as `r#type` is named `type`.
    let text: String

    var isComment: Bool { kind == .comment || kind == .documentation }
}

/// The tokens of a file without its comments, with the bracket that closes each open one.
struct TokenList: Sendable {
    let tokens: [CodeToken]
    /// The index of each bracket's partner, or `nil` for other tokens and brackets without one.
    private let partners: [Int?]

    init(_ tokens: [CodeToken]) {
        self.tokens = tokens
        var partners = [Int?](repeating: nil, count: tokens.count)
        var open: [Int] = []
        for (index, token) in tokens.enumerated() where token.kind == .punctuation {
            switch token.text {
            case "(", "[", "{":
                open.append(index)
            case ")", "]", "}":
                // A bracket nobody closed ends with the bracket around it, so one mistake stays local.
                let opening = token.text == ")" ? "(" : token.text == "]" ? "[" : "{"
                guard let position = open.lastIndex(where: { tokens[$0].text == opening }) else { continue }
                partners[open[position]] = index
                partners[index] = open[position]
                open.removeSubrange(position...)
            default:
                break
            }
        }
        self.partners = partners
    }

    var count: Int { tokens.count }
    var indices: Range<Int> { tokens.indices }
    subscript(index: Int) -> CodeToken { tokens[index] }

    /// The text of the token at `index`, or an empty string outside the file.
    func text(_ index: Int) -> String {
        tokens.indices.contains(index) ? tokens[index].text : ""
    }

    func kind(_ index: Int) -> CodeToken.Kind? {
        tokens.indices.contains(index) ? tokens[index].kind : nil
    }

    /// Whether the token is this punctuation or keyword, and not a string or name that looks like it.
    func isAt(_ index: Int, _ text: String) -> Bool {
        guard tokens.indices.contains(index), tokens[index].text == text else { return false }
        return tokens[index].kind != .string
    }

    func isIdentifier(_ index: Int) -> Bool { kind(index) == .identifier }

    /// The bracket that closes the one at `index`, or `limit` when none does before it.
    func close(of index: Int, limit: Int) -> Int {
        guard tokens.indices.contains(index), let partner = partners[index], partner > index else { return limit }
        return min(partner, limit)
    }

    func isClosed(_ index: Int) -> Bool { tokens.indices.contains(index) && partners[index] != nil }

    /// The first index in `range` outside any bracket opened within it whose token matches.
    func firstIndex(in range: Range<Int>, where matches: (Int) -> Bool) -> Int? {
        var index = range.lowerBound
        while index < range.upperBound {
            if matches(index) { return index }
            index = isOpenBracket(index) ? close(of: index, limit: range.upperBound) + 1 : index + 1
        }
        return nil
    }

    func isOpenBracket(_ index: Int) -> Bool {
        guard kind(index) == .punctuation else { return false }
        return ["(", "[", "{"].contains(tokens[index].text)
    }

    /// The parts of `range` between commas that are outside any bracket opened within it.
    func splitAtCommas(_ range: Range<Int>) -> [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = range.lowerBound
        while start < range.upperBound {
            let end = firstIndex(in: start..<range.upperBound) { isAt($0, ",") } ?? range.upperBound
            if end > start { parts.append(start..<end) }
            start = end + 1
        }
        return parts
    }

    /// The offset where the token at `index` starts, or where the last one ends for an index past it.
    func offset(_ index: Int) -> Int {
        tokens.indices.contains(index) ? tokens[index].range.offset : tokens.last?.range.end ?? 0
    }

    /// The range that a run of tokens covers.
    func range(_ range: Range<Int>) -> SourceRange {
        let first = tokens[range.lowerBound].range
        return SourceRange(
            offset: first.offset, length: tokens[range.upperBound - 1].range.end - first.offset, line: first.line,
            column: first.column
        )
    }
}

extension CodeToken {
    /// Documentation above each code token, by the token's index, with comment marks and shared indentation
    /// removed.
    static func separateDocumentation(
        _ tokens: [CodeToken], cleaned: (String) -> String
    ) -> (code: [CodeToken], documentation: [Int: String]) {
        var code: [CodeToken] = []
        var documentation: [Int: String] = [:]
        var pending: [String] = []
        for token in tokens {
            switch token.kind {
            case .documentation:
                pending.append(cleaned(token.text))
            case .comment:
                break
            default:
                if !pending.isEmpty { documentation[code.count] = pending.joined(separator: "\n") }
                pending = []
                code.append(token)
            }
        }
        return (code, documentation)
    }
}
