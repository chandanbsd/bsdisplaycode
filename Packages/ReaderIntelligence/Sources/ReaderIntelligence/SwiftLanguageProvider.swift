import Foundation

/// Swift syntax highlighter and language provider built on `SwiftLexer`.
/// Maps tokens directly onto the design-system color roles in `baseline/design-system`.
public struct SwiftLanguageProvider: LanguageProvider, Sendable {
    public let descriptor: LanguageDescriptor

    public init(descriptor: LanguageDescriptor = LanguageRegistry.builtIn.descriptor(for: .swift)!) {
        self.descriptor = descriptor
    }

    public func highlight(source: String, path: String = "") -> [SourceHighlightSpan] {
        let tokens = SwiftLexer.tokenize(source).filter { $0.kind != .newline }
        var spans: [SourceHighlightSpan] = []
        spans.reserveCapacity(tokens.count)

        let typeIntroducers: Set<String> = [
            "struct", "class", "enum", "protocol", "actor", "extension", "typealias", "associatedtype", "import",
        ]

        for idx in tokens.indices {
            let token = tokens[idx]
            let prev = idx > 0 ? tokens[idx - 1] : nil
            let next = idx + 1 < tokens.count ? tokens[idx + 1] : nil

            switch token.kind {
            case .keyword:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "keyword"))
            case .controlKeyword:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "controlKeyword"))
            case .directive:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "directive"))
            case .attribute, .macro:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "directive", link: token.kind == .macro ? true : nil))
            case .string:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "string"))
            case .number:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "number"))
            case .comment, .docComment:
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: "comment"))
            case .identifier, .backtickIdentifier:
                let kind: String
                if let prev, prev.kind == .keyword && prev.text == "func" {
                    kind = "method"
                } else if let prev, prev.kind == .keyword && typeIntroducers.contains(prev.text) {
                    kind = "type"
                } else if let next, next.kind == .punctuation && next.text == "(" {
                    kind = isUpperCamel(token.text) ? "type" : "method"
                } else if isUpperCamel(token.text) {
                    kind = "type"
                } else {
                    kind = "identifier"
                }
                spans.append(SourceHighlightSpan(offset: token.offset, length: token.length, kind: kind, link: true))
            case .punctuation, .newline:
                break
            }
        }
        return spans
    }

    public func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        SwiftIndexer.index(source: source, path: path, contentHash: contentHash).0
    }

    private func isUpperCamel(_ text: String) -> Bool {
        let stripped = text.trimmingCharacters(in: CharacterSet(charactersIn: "`"))
        guard let first = stripped.first else { return false }
        return first.isUppercase
    }
}
