import ReaderAssistant
import SwiftUI
import UIKit

/// Source text with line numbers and names that can be tapped.
struct CodeTextView: UIViewRepresentable {
    let pane: ReadingPane
    let theme: CodeTheme
    var conversations = Conversations()
    let onSymbol: (Int) -> Void

    /// What asking a model adds to the page. Without a way to ask, it adds nothing.
    struct Conversations {
        /// The lines that have one.
        var markers: Set<Int> = []
        /// The lines the open one is about. The last ones are the newest and stay in view.
        var question: [ClosedRange<Int>] = []
        /// Asks about lines, or about the text selected in them.
        var ask: ((ClosedRange<Int>, _ selection: String?) -> Void)?
        /// Asks which line, for those who cannot tap one.
        var chooseLine: (() -> Void)?
    }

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
        let padding: CGFloat = page.file.isMarkdown ? 20 : 14
        textView.textContainerInset = UIEdgeInsets(top: 20, left: padding, bottom: 24, right: padding)
        textView.textContainer.lineFragmentPadding = 0
        // Links keep the colors of their syntax role.
        textView.linkTextAttributes = [:]
        textView.delegate = context.coordinator
        context.coordinator.addGutterTap(to: textView)
        textView.accessibilityIdentifier = "source-text"
        return textView
    }

    func updateUIView(_ textView: PositionedTextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onSymbol = onSymbol
        coordinator.ask = conversations.ask
        textView.accessibilityCustomActions = conversations.chooseLine.map { choose in
            [UIAccessibilityCustomAction(name: "Ask About a Line") { _ in
                choose()
                return true
            }]
        }
        defer { coordinator.show(conversations, in: textView) }
        let content = Coordinator.Content(page: page.id, textSize: textSize, theme: theme)
        guard coordinator.content != content else { return }
        let isNewPage = coordinator.content?.page != page.id
        coordinator.content = content

        if page.file.isMarkdown {
            coordinator.startPage(NumberedSource(page.source, hasGutter: false), source: page.source, focusedLine: nil)
            textView.backgroundColor = .systemBackground
            textView.show(markdownSource(for: textView.traitCollection), position: pane.position)
        } else {
            textView.backgroundColor = UIColor(rgb: theme.background)
            let code = CodeText(page: page, theme: theme, traits: textView.traitCollection)
            coordinator.startPage(code.numbered, source: page.source, focusedLine: code.focusedLine)
            textView.show(code.text, position: pane.position, focus: isNewPage ? code.focus : nil)
        }
    }

    private func markdownSource(for traits: UITraitCollection) -> NSAttributedString {
        let font = UIFontMetrics(forTextStyle: .callout)
            .scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular), compatibleWith: traits)
        return NSAttributedString(string: page.source, attributes: [.font: font, .foregroundColor: UIColor.label])
    }

    final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate {
        /// What the text was made from. It is made again only when one of these changes.
        struct Content: Equatable {
            let page: ReadingPage.ID
            let textSize: DynamicTypeSize
            let theme: CodeTheme
        }

        var onSymbol: (Int) -> Void
        var content: Content?
        var ask: ((ClosedRange<Int>, String?) -> Void)?
        private var numbered = NumberedSource("")
        private var source = ""
        private var focusedLine: Int?
        private var shown = Conversations()

        init(onSymbol: @escaping (Int) -> Void) {
            self.onSymbol = onSymbol
        }

        // MARK: - Asking a model

        func startPage(_ numbered: NumberedSource, source: String, focusedLine: Int?) {
            self.numbered = numbered
            self.source = source
            self.focusedLine = focusedLine
            shown = Conversations()
        }

        func show(_ conversations: Conversations, in textView: PositionedTextView) {
            // Markdown source has no line numbers to put a dot beside.
            guard numbered.gutterWidth > 0,
                  shown.markers != conversations.markers || shown.question != conversations.question else { return }
            CodeText.show(
                markers: conversations.markers, replacing: shown.markers, question: conversations.question,
                replacing: shown.question, focusedLine: focusedLine, in: textView.textStorage, numbered: numbered
            )
            if shown.question != conversations.question {
                textView.keepInView(conversations.question.last.map { numbered.shownStart(ofLine: $0.lowerBound) })
            }
            shown = conversations
        }

        func addGutterTap(to textView: UITextView) {
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapGutter))
            tap.delegate = self
            textView.addGestureRecognizer(tap)
        }

        @objc private func tapGutter(_ tap: UITapGestureRecognizer) {
            guard let textView = tap.view as? UITextView, let line = gutterLine(at: tap.location(in: textView), in: textView) else { return }
            ask?(line...line, nil)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard ask != nil, let textView = gestureRecognizer.view as? UITextView else { return false }
            return gutterLine(at: touch.location(in: textView), in: textView) != nil
        }

        /// The line whose number, or the margin before it, is at a point. The later rows of a wrapped line have none.
        private func gutterLine(at point: CGPoint, in textView: UITextView) -> Int? {
            guard numbered.gutterWidth > 0, textView.textStorage.length > 0 else { return nil }
            let inset = textView.textContainerInset
            let inContainer = CGPoint(x: max(0, point.x - inset.left), y: point.y - inset.top)
            guard inContainer.y >= 0, inContainer.y <= textView.layoutManager.usedRect(for: textView.textContainer).maxY else { return nil }
            let character = textView.layoutManager.characterIndex(
                for: inContainer, in: textView.textContainer, fractionOfDistanceBetweenInsertionPoints: nil
            )
            guard let line = numbered.gutterLine(atShown: character) else { return nil }
            // On an empty line the number is the nearest character to everything beside it.
            let gutter = textView.layoutManager.glyphRange(
                forCharacterRange: NSRange(location: numbered.shownStart(ofLine: line), length: numbered.gutterWidth),
                actualCharacterRange: nil
            )
            let place = textView.layoutManager.boundingRect(forGlyphRange: gutter, in: textView.textContainer)
            return inContainer.x <= place.maxX ? line : nil
        }

        func textView(
            _ textView: UITextView, editMenuForTextIn range: NSRange, suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard let ask, range.length > 0 else { return nil }
            let selected = numbered.sourceRange(ofShown: range)
            let text = (source as NSString).substring(with: selected)
            guard !text.allSatisfy(\.isWhitespace) else { return nil }
            let lines = numbered.line(at: selected.location)...numbered.line(at: max(selected.location, NSMaxRange(selected) - 1))
            let action = UIAction(title: "Ask", image: UIImage(systemName: "text.bubble")) { _ in ask(lines, text) }
            return UIMenu(children: [action] + suggestedActions)
        }

        // MARK: - Reading

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            (scrollView as? PositionedTextView)?.recordPosition()
        }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem, defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content,
                  let offset = CodeText.symbolOffset(in: url) else {
                return defaultAction
            }
            return UIAction(title: "Go to Definition", image: UIImage(systemName: "arrow.turn.down.right")) { [weak self] _ in
                self?.onSymbol(offset)
            }
        }
    }
}

/// A text view that stays at the same character when its size or text changes.
final class PositionedTextView: UITextView {
    private var position: ReadingPosition?
    private var viewportSize: CGSize = .zero
    private var pendingLayout = false
    private var applyingPosition = false
    private var initialFocus: Int?
    /// The character that the open chat is about.
    private var pinned: Int?
    private var checksPin = false

    /// Keeps a character in view when something else takes part of the space, such as the chat or the keyboard.
    func keepInView(_ character: Int?) {
        pinned = character
        checksPin = true
        setNeedsLayout()
    }

    func show(_ text: NSAttributedString, position: ReadingPosition, focus: Int? = nil) {
        pendingLayout = true
        self.position = position
        initialFocus = focus
        // UIKit makes this kind of text view without the initial values above, and an empty optional is then a zero.
        pinned = nil
        attributedText = text
        setNeedsLayout()
    }

    override func layoutSubviews() {
        let restore = pendingLayout || viewportSize != bounds.size
        applyingPosition = restore
        super.layoutSubviews()
        defer { applyingPosition = false }
        guard !bounds.isEmpty else { return }
        if restore { restorePosition() }
        if restore || checksPin { showPinned() }
    }

    private func restorePosition() {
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

    private func showPinned() {
        checksPin = false
        guard let pinned, let character = self.position(from: beginningOfDocument, offset: pinned) else { return }
        let line = caretRect(for: character)
        let visible = bounds.inset(by: adjustedContentInset)
        guard line.minY < visible.minY || line.maxY > visible.maxY else { return }
        scroll(to: line.minY - visible.height / 3)
        saveAnchor()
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
