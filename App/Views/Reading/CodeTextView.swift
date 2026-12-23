import SwiftUI
import UIKit

/// Source text with line numbers and names that can be tapped.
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
        let padding: CGFloat = page.file.isMarkdown ? 20 : 14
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
        let content = Coordinator.Content(page: page.id, textSize: textSize, theme: theme)
        guard coordinator.content != content else { return }
        let isNewPage = coordinator.content?.page != page.id
        coordinator.content = content

        if page.file.isMarkdown {
            textView.backgroundColor = .systemBackground
            textView.show(markdownSource(for: textView.traitCollection), position: pane.position)
        } else {
            textView.backgroundColor = UIColor(rgb: theme.background)
            let code = CodeText(page: page, theme: theme, traits: textView.traitCollection)
            textView.show(code.text, position: pane.position, focus: isNewPage ? code.focus : nil)
        }
    }

    private func markdownSource(for traits: UITraitCollection) -> NSAttributedString {
        let font = UIFontMetrics(forTextStyle: .callout)
            .scaledFont(for: .monospacedSystemFont(ofSize: 16, weight: .regular), compatibleWith: traits)
        return NSAttributedString(string: page.source, attributes: [.font: font, .foregroundColor: UIColor.label])
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        /// What the text was made from. It is made again only when one of these changes.
        struct Content: Equatable {
            let page: ReadingPage.ID
            let textSize: DynamicTypeSize
            let theme: CodeTheme
        }

        var onSymbol: (Int) -> Void
        var content: Content?

        init(onSymbol: @escaping (Int) -> Void) {
            self.onSymbol = onSymbol
        }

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
