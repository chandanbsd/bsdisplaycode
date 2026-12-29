import SwiftUI

/// The Markdown a model writes, drawn without a web view, so that nothing in it can load anything.
struct AnswerText: View {
    let text: String

    private enum Block: Hashable {
        case code(String)
        case heading(String)
        case item(marker: String, text: String, depth: Int)
        case text(String)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(Self.blocks(of: text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .code(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(code).font(.system(.footnote, design: .monospaced)).padding(10)
                    }
                    .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
                case .heading(let heading):
                    Text(Self.inline(heading)).font(.headline).accessibilityAddTraits(.isHeader)
                case .item(let marker, let text, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(marker).monospacedDigit().foregroundStyle(.secondary)
                        Text(Self.inline(text))
                    }
                    .padding(.leading, CGFloat(depth) * 16)
                    .accessibilityElement(children: .combine)
                case .text(let text):
                    Text(Self.inline(text))
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }

    /// Splits an answer into what is drawn differently. A code block that is still being written counts as one.
    private static func blocks(of text: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: (fence: String, lines: [String])?
        func endParagraph() {
            guard !paragraph.isEmpty else { return }
            // A table lines up only in a monospaced font.
            let isTable = paragraph.count > 1 && paragraph.allSatisfy { $0.hasPrefix("|") }
            blocks.append(isTable ? .code(paragraph.joined(separator: "\n")) : .text(paragraph.joined(separator: "\n")))
            paragraph = []
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let open = code {
                if trimmed.hasPrefix(open.fence), trimmed.allSatisfy({ $0 == "`" || $0 == "~" }) {
                    blocks.append(.code(open.lines.joined(separator: "\n")))
                    code = nil
                } else {
                    code?.lines.append(line)
                }
            } else if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                endParagraph()
                code = (String(trimmed.prefix { $0 == trimmed.first }), [])
            } else if trimmed.isEmpty {
                endParagraph()
            } else if let heading = trimmed.firstMatch(of: #/^#{1,6}\s+(.+)$/#) {
                endParagraph()
                blocks.append(.heading(String(heading.1)))
            } else if let item = line.firstMatch(of: #/^(\s*)([-*+]|\d{1,3}[.)])\s+(.+)$/#) {
                endParagraph()
                let marker = item.2.first?.isNumber == true ? String(item.2) : "•"
                blocks.append(.item(marker: marker, text: String(item.3), depth: min(4, item.1.count / 2)))
            } else {
                paragraph.append(trimmed)
            }
        }
        if let code { blocks.append(.code(code.lines.joined(separator: "\n"))) }
        endParagraph()
        return blocks
    }
}
