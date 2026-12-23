import Foundation

/// A regular expression that is part of the program, compiled once and matched over UTF-16 text.
///
/// Patterns are written in source, so an invalid one is a programming error and stops the first run.
/// Text supplied by a reader never becomes a pattern without `NSRegularExpression.escapedPattern`.
struct TextPattern: Sendable {
    private let expression: NSRegularExpression

    init(_ pattern: String, options: NSRegularExpression.Options = []) {
        do {
            expression = try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Invalid pattern \(pattern): \(error)")
        }
    }

    func matches(in text: String) -> [NSTextCheckingResult] {
        expression.matches(in: text, range: Self.wholeRange(of: text))
    }

    func forEachMatch(in text: String, _ body: (NSRange) -> Void) {
        expression.enumerateMatches(in: text, range: Self.wholeRange(of: text)) { match, _, _ in
            if let match { body(match.range) }
        }
    }

    func matches(_ text: String) -> Bool {
        firstRange(in: text) != nil
    }

    func firstRange(in text: String) -> NSRange? {
        expression.firstMatch(in: text, range: Self.wholeRange(of: text))?.range
    }

    /// The first capture group of the first match.
    func firstCapture(in text: String) -> String? {
        guard let match = expression.firstMatch(in: text, range: Self.wholeRange(of: text)) else { return nil }
        return Self.groups(of: match, in: text as NSString).first
    }

    /// The first capture group of every match.
    func captures(in text: String) -> [String] {
        captureGroups(in: text).compactMap(\.first)
    }

    /// Every capture group of every match. A group that took no part in its match is empty.
    func captureGroups(in text: String) -> [[String]] {
        let source = text as NSString
        return matches(in: text).map { Self.groups(of: $0, in: source) }
    }

    func removingMatches(in text: String) -> String {
        expression.stringByReplacingMatches(in: text, range: Self.wholeRange(of: text), withTemplate: "")
    }

    private static func groups(of match: NSTextCheckingResult, in source: NSString) -> [String] {
        (1..<match.numberOfRanges).map { group in
            let range = match.range(at: group)
            return range.location == NSNotFound ? "" : source.substring(with: range)
        }
    }

    private static func wholeRange(of text: String) -> NSRange {
        NSRange(location: 0, length: (text as NSString).length)
    }
}
