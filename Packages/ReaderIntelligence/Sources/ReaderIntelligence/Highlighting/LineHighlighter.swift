import Foundation

/// Colors formats in which every line stands on its own.
enum LineHighlighter {
    /// `.xcconfig`: comments, `#include` and `KEY = value // comment`.
    static func xcconfig(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            if line.trimmed.hasPrefix("//") { return [line.whole(.comment)] }
            if line.trimmed.hasPrefix("#include") { return [line.whole(.directive)] }
            guard let equals = line.text.firstIndex(of: "=") else { return [] }
            var spans = [line.span(to: equals, .identifier)]
            if let comment = line.text.range(of: "//") { spans.append(line.span(from: comment.lowerBound, .comment)) }
            return spans
        }
    }

    /// `setup.cfg` and `.ini`: comments, `[section]` headers and keys. An indented line continues a value.
    static func ini(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            if line.trimmed.hasPrefix("#") || line.trimmed.hasPrefix(";") { return [line.whole(.comment)] }
            if line.trimmed.hasPrefix("[") { return [line.whole(.directive)] }
            guard line.text.first?.isWhitespace == false,
                  let separator = line.text.firstIndex(where: { $0 == "=" || $0 == ":" }) else { return [] }
            return [line.span(to: separator, .identifier)]
        }
    }

    /// `requirements.txt`: comments, options and package names.
    static func requirements(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            if line.trimmed.hasPrefix("#") { return [line.whole(.comment)] }
            if line.trimmed.hasPrefix("-") { return [line.whole(.directive)] }
            guard let start = line.text.firstIndex(where: { $0.isLetter || $0.isNumber }) else { return [] }
            let end = line.text[start...].firstIndex { !isNameCharacter($0) } ?? line.text.endIndex
            var spans = [line.span(from: start, to: end, .identifier)]
            if let comment = line.text.range(of: " #") { spans.append(line.span(from: comment.lowerBound, .comment)) }
            return spans
        }
    }

    /// `go.mod` and `go.work`: comments, directives and versions.
    static func goModule(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            let comment = line.text.range(of: "//").map(\.lowerBound)
            var spans = comment.map { [line.span(from: $0, .comment)] } ?? []
            let code = line.text[..<(comment ?? line.text.endIndex)]
            for word in code.split(whereSeparator: \.isWhitespace) {
                let isDirective = goDirectives.contains(String(word)) && word.startIndex == line.text.startIndex
                let isVersion = word.first == "v" && word.dropFirst().first?.isNumber == true || word.first?.isNumber == true
                guard isDirective || isVersion else { continue }
                spans.append(line.span(from: word.startIndex, to: word.endIndex, isDirective ? .keyword : .number))
            }
            return spans
        }
    }

    private static let goDirectives: Set<String> = [
        "exclude", "go", "godebug", "ignore", "module", "replace", "require", "retract", "tool", "toolchain", "use",
    ]

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "_-.".contains(character))
    }

    // MARK: - Lines

    private struct Line {
        let text: String
        /// UTF-16 offset of the line in the file.
        let offset: Int

        var trimmed: String { text.trimmingCharacters(in: .whitespaces) }

        func whole(_ role: SyntaxRole) -> HighlightSpan {
            span(from: text.startIndex, to: text.endIndex, role)
        }

        func span(from start: String.Index? = nil, to end: String.Index? = nil, _ role: SyntaxRole) -> HighlightSpan {
            let range = NSRange((start ?? text.startIndex)..<(end ?? text.endIndex), in: text)
            return HighlightSpan(offset: offset + range.location, length: range.length, role: role)
        }
    }

    private static func highlightLines(of source: String, _ spans: (Line) -> [HighlightSpan]) -> [HighlightSpan] {
        let text = source as NSString
        var result: [HighlightSpan] = []
        var start = 0
        while start < text.length {
            var end = 0
            var contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: start, length: 0))
            let line = Line(text: text.substring(with: NSRange(location: start, length: contentsEnd - start)), offset: start)
            result += spans(line).filter { $0.length > 0 }
            start = end
        }
        return result
    }
}
