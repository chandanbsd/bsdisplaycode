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

    /// `.env`: comments, `export`, and `KEY=value` with the variables in the value.
    static func environment(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            if line.trimmed.hasPrefix("#") { return [line.whole(.comment)] }
            guard let equals = line.text.firstIndex(of: "=") else { return [] }
            let start = line.text.range(of: #"^\s*export\s+"#, options: .regularExpression)
            let value = line.span(from: line.text.index(after: equals), .string)
            return (start.map { [line.span(to: $0.upperBound, .keyword)] } ?? [])
                + [line.span(from: start?.upperBound, to: equals, .identifier), value] + line.variables(from: equals)
        }
    }

    /// `.properties`: comments, and keys up to the first `=`, `:` or blank.
    static func properties(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            if line.trimmed.hasPrefix("#") || line.trimmed.hasPrefix("!") { return [line.whole(.comment)] }
            guard let start = line.text.firstIndex(where: { !$0.isWhitespace }),
                  let end = line.text[start...].firstIndex(where: { "=: \t".contains($0) }) else { return [] }
            return [line.span(from: start, to: end, .identifier), line.span(from: line.text.index(after: end), .string)]
        }
    }

    /// `.gitignore` and its like: comments, and the `!` that takes a pattern back.
    static func ignoreList(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            if line.text.hasPrefix("#") { return [line.whole(.comment)] }
            return line.text.hasPrefix("!") ? [line.whole(.directive)] : []
        }
    }

    /// `.tool-versions`: a tool and its versions on each line.
    static func toolVersions(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            let end = line.text.firstIndex(of: "#") ?? line.text.endIndex
            let words = line.text[..<end].split(whereSeparator: \.isWhitespace)
            return words.enumerated().map { line.span(from: $1.startIndex, to: $1.endIndex, $0 == 0 ? .identifier : .number) }
                + [line.span(from: end, .comment)]
        }
    }

    /// nginx, Apache, Caddy, SSH and other servers: comments, the directive that starts a line, strings and variables.
    static func serverConfig(_ source: String) -> [HighlightSpan] {
        highlightLines(of: source) { line in
            guard let start = line.text.firstIndex(where: { !$0.isWhitespace }) else { return [] }
            if "#;".contains(line.text[start]) { return [line.whole(.comment)] }
            if line.text[start] == "[" || line.text[start] == "<" { return [line.whole(.directive)] }
            guard line.text[start].isLetter || line.text[start] == "_" else { return [] }
            let end = line.text[start...].firstIndex { $0.isWhitespace || "=;{".contains($0) } ?? line.text.endIndex
            let comment = line.text[end...].range(of: " #").map { line.span(from: $0.lowerBound, .comment) }
            return [line.span(from: start, to: end, .identifier)] + line.strings(from: end) + line.variables(from: end)
                + (comment.map { [$0] } ?? [])
        }
    }

    private static let goDirectives: Set<String> = [
        "exclude", "go", "godebug", "ignore", "module", "replace", "require", "retract", "tool", "toolchain", "use",
    ]

    private static func isNameCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || "_-.".contains(character))
    }

    // MARK: - Lines

    private static let variable = TextPattern(#"\$\{[^}]*\}|\$[A-Za-z_]\w*"#)
    private static let quoted = TextPattern(#""(?:\\.|[^"\\])*"|'[^']*'"#)

    private struct Line {
        let text: String
        /// UTF-16 offset of the line in the file.
        let offset: Int

        var trimmed: String { text.trimmingCharacters(in: .whitespaces) }

        /// The parts after `start` that match a pattern.
        private func spans(of pattern: TextPattern, from start: String.Index, _ role: SyntaxRole) -> [HighlightSpan] {
            let first = NSRange(..<start, in: text).length
            return pattern.matches(in: text).map(\.range).filter { $0.location >= first }
                .map { HighlightSpan(offset: offset + $0.location, length: $0.length, role: role) }
        }

        func variables(from start: String.Index) -> [HighlightSpan] { spans(of: LineHighlighter.variable, from: start, .identifier) }
        func strings(from start: String.Index) -> [HighlightSpan] { spans(of: LineHighlighter.quoted, from: start, .string) }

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
