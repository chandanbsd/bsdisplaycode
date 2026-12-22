import SwiftUI
import UIKit

struct CodeTextView: UIViewRepresentable {
    let pane: ReadingPane
    let theme: CodeTheme
    let onSymbol: (Int) -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    private var page: ReadingPage { pane.page }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSymbol: onSymbol)
    }

    func makeUIView(context: Context) -> PositionedTextView {
        let textView = PositionedTextView(usingTextLayoutManager: false)
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        let padding: CGFloat = page.location.file.isCodeView ? 14 : 20
        textView.textContainerInset = UIEdgeInsets(top: 20, left: padding, bottom: 24, right: padding)
        textView.textContainer.lineFragmentPadding = 0
        // Links keep the colors of their syntax role.
        textView.linkTextAttributes = [:]
        textView.delegate = context.coordinator
        textView.accessibilityIdentifier = "source-text"
        return textView
    }

    func updateUIView(_ textView: PositionedTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSymbol = onSymbol
        guard coordinator.page != page.id || coordinator.textSize != textSize || coordinator.theme != theme else { return }

        let newPage = coordinator.page != page.id
        coordinator.page = page.id
        coordinator.textSize = textSize
        coordinator.theme = theme
        if page.location.file.isMarkdown {
            textView.backgroundColor = .systemBackground
            let font = UIFontMetrics(forTextStyle: .callout).scaledFont(
                for: .monospacedSystemFont(ofSize: 16, weight: .regular),
                compatibleWith: textView.traitCollection
            )
            let text = NSAttributedString(string: page.source, attributes: [.font: font, .foregroundColor: UIColor.label])
            textView.show(text, position: pane.position)
            return
        }

        textView.backgroundColor = UIColor(rgb: theme.background)
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .monospacedSystemFont(ofSize: 14, weight: .regular),
            compatibleWith: textView.traitCollection
        )
        let italic = font.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: 0) } ?? font
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let text = NSMutableAttributedString(string: page.source, attributes: [
            .font: font, .foregroundColor: UIColor(rgb: theme.text), .paragraphStyle: paragraph
        ])

        for span in page.highlights where span.offset >= 0 && span.length > 0 && span.offset + span.length <= text.length {
            let range = NSRange(location: span.offset, length: span.length)
            text.addAttribute(.foregroundColor, value: theme.color(for: span.kind), range: range)
            if span.kind == "type", theme.italicTypes {
                text.addAttribute(.font, value: italic, range: range)
            }
            if span.link == true, let destination = URL(string: "reader-symbol://offset/\(span.offset)") {
                text.addAttribute(.link, value: destination, range: range)
            }
        }

        let source = page.source as NSString
        let starts = lineStarts(in: source)
        let numberWidth = String(starts.count).count + 2
        var focus: Int?

        if let offset = page.location.offset, offset >= 0, offset < source.length {
            let line = source.lineRange(for: NSRange(location: offset, length: 0))
            let index = starts.firstIndex(of: line.location) ?? 0
            text.addAttribute(.backgroundColor, value: UIColor.systemBlue.withAlphaComponent(0.13), range: line)
            focus = offset + (index + 1) * numberWidth
        }

        for (index, start) in starts.enumerated().reversed() {
            let number = String(index + 1)
            let gutter = String(repeating: " ", count: numberWidth - number.count - 2) + number + "  "
            text.insert(NSAttributedString(string: gutter, attributes: [
                .font: font, .foregroundColor: UIColor(rgb: theme.lineNumber).withAlphaComponent(0.55), .paragraphStyle: paragraph
            ]), at: start)
        }

        textView.show(text, position: pane.position, focus: newPage ? focus : nil)
    }

    private func lineStarts(in source: NSString) -> [Int] {
        var starts = [0]
        var offset = 0
        while offset < source.length {
            var end = 0
            source.getLineStart(nil, end: &end, contentsEnd: nil, for: NSRange(location: offset, length: 0))
            if end < source.length || source.character(at: end - 1) == 10 || source.character(at: end - 1) == 13 {
                starts.append(end)
            }
            offset = end
        }
        return starts
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var onSymbol: (Int) -> Void
        var page: ReadingPage.ID?
        var textSize: DynamicTypeSize?
        var theme: CodeTheme?

        init(onSymbol: @escaping (Int) -> Void) {
            self.onSymbol = onSymbol
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            (scrollView as? PositionedTextView)?.recordPosition()
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content,
                  url.scheme == "reader-symbol", let offset = Int(url.lastPathComponent) else {
                return defaultAction
            }
            return UIAction(title: "Go to Definition", image: UIImage(systemName: "arrow.turn.down.right")) { [weak self] _ in
                self?.onSymbol(offset)
            }
        }
    }
}

final class PositionedTextView: UITextView {
    private var position: ReadingPosition?
    private var viewportSize: CGSize = .zero
    private var pendingLayout = false
    private var applyingPosition = false
    private var initialFocus: Int?

    func show(_ text: NSAttributedString, position: ReadingPosition, focus: Int? = nil) {
        pendingLayout = true
        self.position = position
        initialFocus = focus
        attributedText = text
        setNeedsLayout()
    }

    override func layoutSubviews() {
        let restore = pendingLayout || viewportSize != bounds.size
        applyingPosition = restore
        super.layoutSubviews()
        defer { applyingPosition = false }
        guard restore, !bounds.isEmpty else { return }
        viewportSize = bounds.size
        pendingLayout = false
        layoutManager.ensureLayout(for: textContainer)

        if let anchor = position?.text,
           let character = self.position(from: beginningOfDocument, offset: anchor.character) {
            scroll(to: caretRect(for: character).minY + anchor.verticalOffset)
        } else if let initialFocus,
                  let character = self.position(from: beginningOfDocument, offset: initialFocus) {
            scroll(to: caretRect(for: character).minY - textContainerInset.top)
            saveAnchor()
        } else {
            scroll(to: 0)
        }
        initialFocus = nil
    }

    private func scroll(to top: CGFloat) {
        let inset = adjustedContentInset
        let textHeight = layoutManager.usedRect(for: textContainer).maxY
        let fullHeight = textContainerInset.top + textHeight + textContainerInset.bottom
        let maximum = max(-inset.top, fullHeight - bounds.height + inset.bottom)
        let target = min(maximum, max(-inset.top, top - inset.top))
        setContentOffset(CGPoint(x: -inset.left, y: target), animated: false)
    }

    func recordPosition() {
        guard !applyingPosition, !pendingLayout, viewportSize == bounds.size else { return }
        saveAnchor()
    }

    private func saveAnchor() {
        let top = contentOffset.y + adjustedContentInset.top
        let point = CGPoint(x: textContainerInset.left, y: max(top, textContainerInset.top))
        guard let character = closestPosition(to: point) else { return }
        position?.text = ReadingPosition.TextAnchor(
            character: offset(from: beginningOfDocument, to: character),
            verticalOffset: top - caretRect(for: character).minY
        )
    }
}
