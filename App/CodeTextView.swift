import SwiftUI
import UIKit

struct CodeTextView: UIViewRepresentable {
    let page: ReadingPage
    let theme: CodeTheme
    let onSymbol: (Int) -> Void

    @Environment(\.dynamicTypeSize) private var textSize

    func makeCoordinator() -> Coordinator {
        Coordinator(onSymbol: onSymbol)
    }

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.textContainerInset = UIEdgeInsets(top: 20, left: 14, bottom: 24, right: 14)
        textView.textContainer.lineFragmentPadding = 0
        // Links keep the colors of their syntax role.
        textView.linkTextAttributes = [:]
        textView.delegate = context.coordinator
        textView.accessibilityIdentifier = "source-text"
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSymbol = onSymbol
        guard coordinator.page != page.id || coordinator.textSize != textSize || coordinator.theme != theme else { return }

        let newPage = coordinator.page != page.id
        coordinator.page = page.id
        coordinator.textSize = textSize
        coordinator.theme = theme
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
        var focus: NSRange?

        if let offset = page.location.offset, offset >= 0, offset < source.length {
            let line = source.lineRange(for: NSRange(location: offset, length: 0))
            let index = starts.firstIndex(of: line.location) ?? 0
            text.addAttribute(.backgroundColor, value: UIColor.systemBlue.withAlphaComponent(0.13), range: line)
            focus = NSRange(location: offset + (index + 1) * numberWidth, length: 0)
        }

        for (index, start) in starts.enumerated().reversed() {
            let number = String(index + 1)
            let gutter = String(repeating: " ", count: numberWidth - number.count - 2) + number + "  "
            text.insert(NSAttributedString(string: gutter, attributes: [
                .font: font, .foregroundColor: UIColor(rgb: theme.lineNumber).withAlphaComponent(0.55), .paragraphStyle: paragraph
            ]), at: start)
        }

        let offset = textView.contentOffset
        textView.attributedText = text
        if !newPage {
            textView.setContentOffset(offset, animated: false)
        }
        if newPage, let focus {
            DispatchQueue.main.async { [weak textView] in
                guard coordinator.page == page.id else { return }
                textView?.scrollRangeToVisible(focus)
            }
        } else if newPage {
            textView.setContentOffset(.zero, animated: false)
        }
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
