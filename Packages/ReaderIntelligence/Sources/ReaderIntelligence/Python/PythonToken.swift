import Foundation

struct PythonToken: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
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

    let kind: Kind
    let range: SourceRange
    let text: String
    /// True for the first token of a logical line (comments never start one).
    let isLineStart: Bool
    /// Width of the leading whitespace of the logical line, with tabs advancing to multiples of 8.
    /// Meaningful only when `isLineStart` is true.
    let indent: Int
    /// True for the pieces of an f-string or t-string, so a docstring is never mistaken for one.
    let isInterpolated: Bool

    func isPunctuation(_ symbol: String) -> Bool { kind == .punctuation && text == symbol }
    func isKeyword(_ word: String) -> Bool { kind == .keyword && text == word }

    var opensBracket: Bool { isPunctuation("(") || isPunctuation("[") || isPunctuation("{") }
    var closesBracket: Bool { isPunctuation(")") || isPunctuation("]") || isPunctuation("}") }

    /// Whether the token can be part of a dotted name. The lexer colors `self` and `cls` as keywords, but they
    /// are ordinary names.
    var isNameLike: Bool { kind == .identifier || isKeyword("self") || isKeyword("cls") }

    var isPlainString: Bool { kind == .string && !isInterpolated }

    /// The text between a string literal's quotes, without its prefix. Escapes stay as written.
    var stringContents: String {
        let literal = text.drop { $0 != "'" && $0 != "\"" }
        guard let quote = literal.first else { return "" }
        let isTriple = literal.count >= 6 && literal.hasPrefix(String(repeating: quote, count: 3))
        let quoteLength = isTriple ? 3 : 1
        let body = literal.dropFirst(quoteLength)
        return String(literal.count >= quoteLength * 2 ? body.dropLast(quoteLength) : body)
    }
}

/// Questions about a run of tokens, such as one statement or argument list.
extension Array where Element == PythonToken {
    /// Index of the bracket that closes the one at `open`, or the last index when it is never closed.
    func matchingClose(from open: Int) -> Int {
        var depth = 0
        for index in open..<count {
            if self[index].opensBracket { depth += 1 }
            if self[index].closesBracket {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return count - 1
    }

    /// The closing index of each bracket that is closed, by its opening index.
    var bracketPairs: [Int: Int] {
        var pairs: [Int: Int] = [:]
        var open: [Int] = []
        for (index, token) in enumerated() {
            if token.opensBracket { open.append(index) }
            if token.closesBracket, let start = open.popLast() { pairs[start] = index }
        }
        return pairs
    }

    /// The parts between commas that are outside any bracket opened within `start..<end`.
    func splitAtCommas(from start: Int, to end: Int) -> [[PythonToken]] {
        var parts = self[Swift.min(start, end)..<end].split(separator: ",")
        // A trailing comma ends the last part and does not start another.
        if parts.last?.isEmpty == true { parts.removeLast() }
        return parts
    }

    /// The statements of one logical line, which `;` separates.
    var statements: [[PythonToken]] {
        self[...].split(separator: ";").filter { !$0.isEmpty }
    }

    /// Indexes of the tokens outside any bracket. A lambda's parameters and colon are left out, because that
    /// colon does not end a header or start an annotation.
    var topLevelIndices: [Int] {
        var result: [Int] = []
        var depth = 0
        var openLambdas = 0
        for (index, token) in enumerated() {
            if token.opensBracket {
                depth += 1
            } else if token.closesBracket {
                depth = Swift.max(0, depth - 1)
            } else if depth > 0 {
                continue
            } else if token.isKeyword("lambda") {
                openLambdas += 1
            } else if openLambdas > 0 {
                if token.isPunctuation(":") { openLambdas -= 1 }
            } else {
                result.append(index)
            }
        }
        return result
    }

    /// Index of the first token outside any bracket or lambda header that matches.
    func firstTopLevel(_ predicate: (PythonToken) -> Bool) -> Int? {
        topLevelIndices.first { predicate(self[$0]) }
    }

    /// The dotted name the tokens start with, or an empty string.
    var dottedName: String {
        var parts: [String] = []
        var index = 0
        while index < count, self[index].kind == .identifier || self[index].kind == .keyword {
            parts.append(self[index].text)
            guard index + 2 < count, self[index + 1].isPunctuation(".") else { break }
            index += 2
        }
        return parts.joined(separator: ".")
    }

    /// The dotted callee when the tokens are one call and nothing else, such as `models.Order(...)`.
    var calledName: String? {
        let name = dottedName
        let open = name.split(separator: ".").count * 2 - 1
        guard !name.isEmpty, open < count, self[open].isPunctuation("("), matchingClose(from: open) == count - 1
        else { return nil }
        return name
    }

    /// The text of a value that is nothing but plain string literals, which Python joins.
    var stringValue: String? {
        guard !isEmpty, allSatisfy(\.isPlainString) else { return nil }
        return map(\.stringContents).joined()
    }
}

extension ArraySlice where Element == PythonToken {
    /// How many brackets are still open at the end.
    var bracketDepth: Int {
        reduce(0) { depth, token in
            token.opensBracket ? depth + 1 : token.closesBracket ? Swift.max(0, depth - 1) : depth
        }
    }

    fileprivate func split(separator: String) -> [[PythonToken]] {
        var parts: [[PythonToken]] = []
        var current: [PythonToken] = []
        var depth = 0
        for token in self {
            if token.opensBracket { depth += 1 }
            if token.closesBracket { depth = Swift.max(0, depth - 1) }
            if depth == 0, token.isPunctuation(separator) {
                parts.append(current)
                current = []
            } else {
                current.append(token)
            }
        }
        return parts + [current]
    }
}
