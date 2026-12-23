import UIKit
import ReaderIntelligence

/// A page of code as attributed text: colors, links on names and a gutter of line numbers.
struct CodeText {
    let text: NSAttributedString
    /// Where the page's location is in `text`, which the gutter has pushed along.
    let focus: Int?

    private static let symbolScheme = "reader-symbol"
    private static let highlightOpacity: CGFloat = 0.13
    private static let lineNumberOpacity: CGFloat = 0.55

    init(page: ReadingPage, theme: CodeTheme, traits: UITraitCollection) {
        let font = UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: .monospacedSystemFont(ofSize: 14, weight: .regular), compatibleWith: traits)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let text = NSMutableAttributedString(string: page.source, attributes: [
            .font: font, .foregroundColor: UIColor(rgb: theme.text), .paragraphStyle: paragraph,
        ])
        Self.color(text, with: page.highlights, theme: theme, font: font)

        let source = page.source as NSString
        let lineStarts = Self.lineStarts(in: source)
        let gutterWidth = String(lineStarts.count).count + 2
        focus = page.location.offset.flatMap { offset in
            guard (0..<source.length).contains(offset) else { return nil }
            let line = source.lineRange(for: NSRange(location: offset, length: 0))
            text.addAttribute(
                .backgroundColor, value: UIColor.systemBlue.withAlphaComponent(Self.highlightOpacity), range: line
            )
            let lineIndex = lineStarts.firstIndex(of: line.location) ?? 0
            return offset + (lineIndex + 1) * gutterWidth
        }

        // From the last line to the first, so an insertion does not move the lines that are still to come.
        for (index, start) in lineStarts.enumerated().reversed() {
            let number = String(index + 1)
            let padding = String(repeating: " ", count: gutterWidth - number.count - 2)
            text.insert(NSAttributedString(string: "\(padding)\(number)  ", attributes: [
                .font: font, .paragraphStyle: paragraph,
                .foregroundColor: UIColor(rgb: theme.lineNumber).withAlphaComponent(Self.lineNumberOpacity),
            ]), at: start)
        }
        self.text = text
    }

    /// The offset in the source that a link on a name stands for.
    static func symbolOffset(in url: URL) -> Int? {
        url.scheme == symbolScheme ? Int(url.lastPathComponent) : nil
    }

    private static func color(
        _ text: NSMutableAttributedString, with highlights: [HighlightSpan], theme: CodeTheme, font: UIFont
    ) {
        let italic = font.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: 0) } ?? font
        for span in highlights where span.offset >= 0 && span.length > 0 && span.offset + span.length <= text.length {
            let range = NSRange(location: span.offset, length: span.length)
            text.addAttribute(.foregroundColor, value: theme.color(for: span.role), range: range)
            if span.role == .type, theme.italicTypes { text.addAttribute(.font, value: italic, range: range) }
            if span.isLink, let link = URL(string: "\(symbolScheme)://offset/\(span.offset)") {
                text.addAttribute(.link, value: link, range: range)
            }
        }
    }

    /// The offset of every line, including the empty one after a final line break.
    private static func lineStarts(in source: NSString) -> [Int] {
        var starts = [0]
        var offset = 0
        while offset < source.length {
            var end = 0
            var contentsEnd = 0
            source.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: offset, length: 0))
            if contentsEnd < end { starts.append(end) }
            offset = end
        }
        return starts
    }
}
