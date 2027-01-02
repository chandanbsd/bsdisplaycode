import SwiftUI

/// A file under its header, as code, rendered Markdown or a resource preview.
struct ReadingPaneView: View {
    let pane: ReadingPane
    let isSecond: Bool
    @Environment(ReaderModel.self) private var model
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ThemeChoice.storageKey) private var themeChoice = ThemeChoice.system
    @State private var isChoosingLine = false
    @State private var chosenLine = ""
    @State private var diagram: MarkdownDiagram?
    @AppStorage("assistantKnowsLineNumbers") private var knowsLineNumbers = false

    var body: some View {
        VStack(spacing: 0) {
            ReadingPaneHeader(pane: pane, isSecond: isSecond)
            Divider()
            if !knowsLineNumbers, !isSecond, showsLineNumbers, model.session?.assistant.isAvailable == true { lineNumberHint }
            content
        }
        .fullScreenCover(item: $diagram) { DiagramSheet(diagram: $0) }
        .alert("Ask About a Line", isPresented: $isChoosingLine) {
            TextField("Line Number", text: $chosenLine).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) {}
            Button("Ask") { if let line = Int(chosenLine), line > 0 { model.ask(about: line...line, in: pane) } }
        }
    }

    private var showsLineNumbers: Bool { !pane.file.isMarkdown && (!pane.file.hasPreview || pane.position.showsSource) }

    private var lineNumberHint: some View {
        HStack(spacing: 10) {
            Image(systemName: "text.bubble").foregroundStyle(.tint).accessibilityHidden(true)
            Text("Tap a line number to ask about that line.")
            Spacer(minLength: 0)
            Button("Dismiss", systemImage: "xmark") { knowsLineNumbers = true }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .font(.footnote)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private var conversations: CodeTextView.Conversations {
        guard let assistant = model.session?.assistant, assistant.isAvailable else { return .init() }
        return .init(
            markers: Set(assistant.markers(in: pane.page).keys), question: assistant.linesInQuestion(in: pane.page),
            ask: { lines, selection in
                if selection == nil { knowsLineNumbers = true }
                model.ask(about: lines, selection: selection, in: pane)
            },
            chooseLine: {
                chosenLine = ""
                isChoosingLine = true
            }
        )
    }

    @ViewBuilder
    private var content: some View {
        if pane.file.isMarkdown, !pane.position.showsSource {
            MarkdownView(pane: pane, routesLocalLinks: model.isSplit, onLink: follow, onDiagram: { diagram = $0 })
        } else if pane.file.hasPreview, !pane.position.showsSource, let workspace = model.workspace {
            ResourcePreviewView(file: pane.file, source: pane.page.source, workspace: workspace)
        } else {
            CodeTextView(
                pane: pane, theme: themeChoice.codeTheme(for: colorScheme), conversations: conversations
            ) { offset in
                Task { await model.followName(at: offset, from: pane) }
            }
        }
    }

    private func follow(_ url: URL) {
        if url.scheme == MarkdownView.documentScheme {
            Task { await model.openMarkdownLink(to: url, from: pane.id) }
        } else if ["https", "http", "mailto"].contains(url.scheme) {
            openURL(url)
        }
    }
}

private struct ReadingPaneHeader: View {
    let pane: ReadingPane
    let isSecond: Bool
    @Environment(ReaderModel.self) private var model

    var body: some View {
        // The picker moves under the title when both do not fit on one line.
        ViewThatFits(in: .horizontal) {
            HStack {
                title
                Spacer(minLength: 0)
                viewPicker
                askButton
                if isSecond { secondPaneControls }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    title
                    Spacer(minLength: 0)
                    askButton
                    if isSecond { secondPaneControls }
                }
                viewPicker
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(pane.file.name)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                if model.isSplit, !isSecond { Text("Main").fontWeight(.semibold) }
                if let external = pane.file.external {
                    Text(external.title).fontWeight(.semibold)
                    Text("\(external.library) \(external.version)")
                } else {
                    if !pane.file.folder.isEmpty { Text(pane.file.folder) }
                    if let session = model.session, let repository = session.workspace.repository {
                        let commit = repository.revision.prefix(7)
                        Text(commit).fontDesign(.monospaced).accessibilityLabel("Commit \(commit)")
                        if let result = session.pullResult { Text(result) }
                    }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var viewPicker: some View {
        if pane.file.isMarkdown || pane.file.hasPreview {
            @Bindable var position = pane.position
            Picker(pane.file.isMarkdown ? "Markdown view" : "Resource view", selection: $position.showsSource) {
                Text("Source").tag(true)
                Text(pane.file.isMarkdown ? "Rendered" : "Preview").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(idealWidth: 166, maxWidth: 200)
        }
    }

    @ViewBuilder
    private var askButton: some View {
        if model.session?.assistant.isAvailable == true {
            Button("Ask", systemImage: "text.bubble") { model.ask(in: pane) }
                .buttonStyle(.borderless)
                .accessibilityLabel("Ask about \(pane.file.name)")
        }
    }

    private var secondPaneControls: some View {
        HStack(spacing: 12) {
            Button("Back", systemImage: "chevron.backward") { Task { await model.goBackInSecondPane() } }
                .labelStyle(.iconOnly)
                .accessibilityLabel("Back in second pane")
                .disabled(!model.canGoBackInSecondPane)
            Button("Make Main", systemImage: "arrow.left.arrow.right") { model.makeSecondPaneMain() }
        }
        .buttonStyle(.borderless)
        .disabled(!model.isIdle)
    }
}
