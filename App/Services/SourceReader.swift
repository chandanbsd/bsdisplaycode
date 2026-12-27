import Foundation
import ReaderIntelligence

/// Turns a location into a page, away from the main thread so that a long file does not stop scrolling.
actor SourceReader {
    private let csharp: CSharpAnalyzer

    init(csharp: CSharpAnalyzer) {
        self.csharp = csharp
    }

    func read(_ location: ReadingLocation, in workspace: SourceWorkspace) throws -> ReadingPage {
        let file = location.file
        let source = try workspace.text(of: file)
        guard file.isMarkdown else {
            return ReadingPage(location: location, source: source, highlights: highlights(of: source, in: file))
        }
        let document = NativeBuffer.git(reader_markdown(source)).map(MarkdownDocument.init)
        if let fragment = location.fragment, document?.anchors.contains(fragment) != true {
            throw ReaderError("The Markdown heading is unavailable.")
        }
        return ReadingPage(location: location, source: source, markdown: document)
    }

    /// Whether a page still shows what its file holds. Other apps can change an open folder.
    func isCurrent(_ page: ReadingPage, in workspace: SourceWorkspace) throws -> Bool {
        try workspace.text(of: page.file) == page.source
    }

    private func highlights(of source: String, in file: SourceFile) -> [HighlightSpan] {
        guard let language = file.language?.id else { return [] }
        if language == .csharp { return csharp.highlight(source) }
        let spans = LanguageRegistry.builtIn.highlight(source, as: language)
        return file.hasIndexedNames ? spans : spans.map(\.withoutLink)
    }
}
