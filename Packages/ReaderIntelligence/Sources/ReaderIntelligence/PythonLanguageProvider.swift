import Foundation

/// Python syntax highlighter and language provider built on `PythonLexer`.
/// Maps tokens onto the design-system color roles in `baseline/design-system`.
public struct PythonLanguageProvider: LanguageProvider, Sendable {
    public let descriptor: LanguageDescriptor

    public init(descriptor: LanguageDescriptor = LanguageRegistry.builtIn.descriptor(for: .python)!) {
        self.descriptor = descriptor
    }

    public func highlight(source: String, path: String = "") -> [SourceHighlightSpan] {
        let tokens = PythonLexer.tokenize(source).filter { $0.kind != .newline }
        var spans: [SourceHighlightSpan] = []
        spans.reserveCapacity(tokens.count)

        // Index of the last token that belongs to the dotted name of the decorator being read.
        var decoratorNameEnd = -1
        // For each open bracket: whether it opens the arguments of a call.
        var bracketIsCall: [Bool] = []

        for idx in tokens.indices {
            let token = tokens[idx]
            let prev = idx > 0 ? tokens[idx - 1] : nil
            let next = idx + 1 < tokens.count ? tokens[idx + 1] : nil

            switch token.kind {
            case .keyword:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "keyword"))
            case .controlKeyword:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "controlKeyword"))
            case .string:
                // A short string standing alone as a call's argument may name something: a template, a model,
                // a route. It is tappable, and following it resolves only if a framework rule applies.
                let isArgument = bracketIsCall.last == true
                    && (prev.map { $0.kind == .punctuation && ($0.text == "(" || $0.text == ",") }
                        ?? false || (prev?.text == "=" && idx >= 2 && tokens[idx - 2].kind == .identifier))
                    && (next.map { $0.kind == .punctuation && ($0.text == ")" || $0.text == ",") } ?? false)
                let looksLikeReference = !token.isInterpolated && token.length <= 100 && token.length > 2
                    && !token.text.contains(where: { $0 == " " || $0 == "\n" || $0 == "\t" })
                spans.append(SourceHighlightSpan(
                    offset: token.offset, length: token.length, kind: "string",
                    link: isArgument && looksLikeReference ? true : nil
                ))
            case .number:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "number"))
            case .comment:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "comment"))
            case .punctuation:
                if token.text == "(" || token.text == "[" || token.text == "{" {
                    bracketIsCall.append(token.text == "(" && (prev.map { $0.kind == .identifier } ?? false))
                } else if token.text == ")" || token.text == "]" || token.text == "}" {
                    _ = bracketIsCall.popLast()
                }
                if token.isLineStart && token.text == "@" {
                    decoratorNameEnd = Self.decoratorNameEnd(in: tokens, after: idx)
                    spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "directive"))
                } else if idx <= decoratorNameEnd, token.text == "." {
                    spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "directive"))
                }
            case .identifier:
                if idx <= decoratorNameEnd {
                    spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "directive", link: true))
                    continue
                }
                let kind: String
                if let prev, prev.kind == .keyword && prev.text == "def" {
                    kind = "method"
                } else if let prev, prev.kind == .keyword && prev.text == "class" {
                    kind = "type"
                } else if let prev, prev.kind == .keyword && prev.text == "type", prev.isLineStart {
                    kind = "type"
                } else if let next, next.kind == .punctuation && next.text == "(" {
                    kind = Self.isTypeName(token.text) ? "type" : "method"
                } else if Self.isTypeName(token.text) {
                    kind = "type"
                } else {
                    kind = "identifier"
                }
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: kind, link: true))
            case .newline:
                break
            }
        }
        return spans
    }

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        PythonIndexer.index(source: source, path: path, contentHash: contentHash)
    }

    /// A name is a type name when it starts with a capital letter and is not an ALL_CAPS constant.
    static func isTypeName(_ text: String) -> Bool {
        let stripped = text.drop { $0 == "_" }
        guard let first = stripped.first, first.isUppercase else { return false }
        return stripped.contains { $0.isLowercase } || stripped.count == 1
    }

    /// Returns the index of the last token of the dotted name that follows the `@` at `index`.
    private static func decoratorNameEnd(in tokens: [PythonToken], after index: Int) -> Int {
        var cursor = index + 1
        var last = index
        while cursor < tokens.count, tokens[cursor].kind == .identifier || tokens[cursor].kind == .keyword {
            last = cursor
            if cursor + 2 < tokens.count, tokens[cursor + 1].kind == .punctuation, tokens[cursor + 1].text == ".",
               tokens[cursor + 1].line == tokens[cursor].line {
                last = cursor + 1
                cursor += 2
            } else {
                break
            }
        }
        return last
    }
}
