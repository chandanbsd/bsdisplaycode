import Foundation
import Observation
import ReaderIntelligence

/// A place in a file: a UTF-16 offset in code, or a heading in rendered Markdown.
struct ReadingLocation: Sendable {
    let file: SourceFile
    var offset: Int?
    var fragment: String?
}

/// A file made ready to show.
struct ReadingPage: Identifiable, Sendable {
    let id = UUID()
    let location: ReadingLocation
    let source: String
    var highlights: [HighlightSpan] = []
    var markdown: MarkdownDocument?

    var file: SourceFile { location.file }
}

/// How one page is being read. It outlives the views, so going back or splitting the window restores it.
@Observable @MainActor
final class ReadingPosition {
    /// Whether source is shown in place of rendered Markdown or a resource preview.
    var showsSource = false
    @ObservationIgnored var text: TextAnchor?
    @ObservationIgnored var markdown: MarkdownBookmark?

    /// The character at the top of the view, and how far it is scrolled past.
    struct TextAnchor {
        let character: Int
        let verticalOffset: CGFloat
    }
}

struct ReadingPane: Identifiable {
    let page: ReadingPage
    let position: ReadingPosition

    var id: ReadingPage.ID { page.id }
    var file: SourceFile { page.file }
}

/// One reading pane and the places it can go back to.
struct PaneHistory {
    struct Entry {
        let location: ReadingLocation
        let position: ReadingPosition
    }

    private(set) var pane: ReadingPane?
    private(set) var entries: [Entry] = []

    var canGoBack: Bool { !entries.isEmpty }

    /// Shows a page, and remembers the current one. `origin` is the exact place that was left, when it is known.
    @MainActor
    mutating func show(_ page: ReadingPage, from origin: ReadingLocation? = nil) {
        if let pane { entries.append(Entry(location: origin ?? pane.page.location, position: pane.position)) }
        pane = ReadingPane(page: page, position: ReadingPosition())
    }

    /// Returns to the last entry, whose page was read again.
    mutating func goBack(to page: ReadingPage) {
        guard let entry = entries.popLast() else { return }
        pane = ReadingPane(page: page, position: entry.position)
    }

    /// Shows the page after its file was read again, at the same place.
    mutating func refresh(with page: ReadingPage) {
        guard let pane else { return }
        self.pane = ReadingPane(page: page, position: pane.position)
    }

    /// Replaces the page and forgets where it was reached from.
    mutating func replace(with pane: ReadingPane?) {
        self.pane = pane
        entries.removeAll()
    }
}
