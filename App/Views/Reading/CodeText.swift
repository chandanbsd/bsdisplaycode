import ReaderAssistant
import ReaderIntelligence
import UIKit

/// A page of code as attributed text: colors, links on names and a gutter of line numbers.
struct CodeText {
    let text: NSAttributedString
    /// Where the lines are in `text`, which has a gutter in front of each.
    let numbered: NumberedSource
    /// Where the page's location is in `text`, which the gutter has pushed along.
    let focus: Int?
    /// The line of that location, which is highlighted.
    let focusedLine: Int?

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
        let numbered = NumberedSource(page.source)
        self.numbered = numbered
        focusedLine = page.location.offset.flatMap { offset in
            guard (0..<source.length).contains(offset) else { return nil }
            return numbered.line(at: offset)
        }
        focus = focusedLine.flatMap { line in
            page.location.offset.map { $0 + line * numbered.gutterWidth }
        }

        // From the last line to the first, so an insertion does not move the lines that are still to come.
        let gutter: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: paragraph,
            .foregroundColor: UIColor(rgb: theme.lineNumber).withAlphaComponent(Self.lineNumberOpacity),
        ]
        for (index, start) in numbered.lineStarts.enumerated().reversed() {
            let number = String(index + 1)
            let padding = String(repeating: " ", count: numbered.gutterWidth - number.count - 2)
            text.insert(NSAttributedString(string: "\(padding)\(number)  ", attributes: gutter), at: start)
        }
        if let focusedLine { Self.highlight(focusedLine...focusedLine, in: text, numbered: numbered) }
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

    // MARK: - Conversations

    /// Shows which lines have a conversation, with a dot after their number, and which lines the open one is about.
    /// The text keeps its length, so the page stays where it is.
    static func show(
        markers: Set<Int>, replacing oldMarkers: Set<Int>, question: ClosedRange<Int>?, replacing oldQuestion: ClosedRange<Int>?,
        focusedLine: Int?, in text: NSMutableAttributedString, numbered: NumberedSource
    ) {
        text.beginEditing()
        defer { text.endEditing() }
        for line in markers.symmetricDifference(oldMarkers) where (1...numbered.lineStarts.count).contains(line) {
            let place = NSRange(location: numbered.shownStart(ofLine: line) + numbered.gutterWidth - 2, length: 1)
            var attributes = text.attributes(at: place.location - 1, effectiveRange: nil)
            if markers.contains(line) { attributes[.foregroundColor] = UIColor.tintColor }
            text.replaceCharacters(in: place, with: NSAttributedString(string: markers.contains(line) ? "•" : " ", attributes: attributes))
        }
        guard question != oldQuestion else { return }
        if let oldQuestion { text.removeAttribute(.backgroundColor, range: range(of: oldQuestion, in: text, numbered: numbered)) }
        for lines in [focusedLine.map { $0...$0 }, question].compactMap({ $0 }) { highlight(lines, in: text, numbered: numbered) }
    }

    private static func highlight(_ lines: ClosedRange<Int>, in text: NSMutableAttributedString, numbered: NumberedSource) {
        text.addAttribute(
            .backgroundColor, value: UIColor.systemBlue.withAlphaComponent(highlightOpacity),
            range: range(of: lines, in: text, numbered: numbered)
        )
    }

    private static func range(of lines: ClosedRange<Int>, in text: NSAttributedString, numbered: NumberedSource) -> NSRange {
        let count = numbered.lineStarts.count
        let start = numbered.shownStart(ofLine: min(lines.lowerBound, count))
        let end = lines.upperBound < count ? numbered.shownStart(ofLine: lines.upperBound + 1) : text.length
        return NSRange(location: start, length: max(0, end - start))
    }
}
