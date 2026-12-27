import SwiftUI
import UniformTypeIdentifiers

/// One window: the library or the open workspace beside what is being read.
struct ReaderScreen: View {
    private let services: ReaderServices
    @AppStorage(ThemeChoice.storageKey) private var themeChoice = ThemeChoice.system
    @State private var model: ReaderModel
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var isChoosingFolder = false
    @State private var isCloning = false
    @State private var panel: ReaderPanel?

    init(services: ReaderServices) {
        self.services = services
        _model = State(initialValue: ReaderModel(services: services))
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 360)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .readerDialogs(model)
        .sheet(item: $panel) { panel in
            switch panel {
            case .rules: FrameworkRulesView()
            case .symbols: SymbolSearchSheet()
            case .outline(let file): OutlineView(file: file)
            case .settings: SettingsView(services: services)
            }
        }
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url): Task { await model.openFolder(url) }
            case .failure(let error): model.errorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $isCloning) {
            CloneSheet { address in Task { await model.clone(address) } }
        }
        // After the sheets, so that they get the model too.
        .environment(model)
        .environment(services.assistant)
        .task { await model.loadLibrary() }
        // In a narrow window only one column shows, so whatever opens has to come to the front.
        .onChange(of: [model.mainPane?.id, model.secondPane?.id]) {
            compactColumn = model.session == nil ? .sidebar : .detail
        }
        .onChange(of: themeChoice, initial: true) { _, choice in choice.applyToWindows() }
    }

    @ViewBuilder
    private var sidebar: some View {
        if let session = model.session {
            WorkspaceSidebar(session: session)
        } else {
            LibrarySidebar(isCloning: $isCloning, isChoosingFolder: $isChoosingFolder)
        }
    }

    private var detail: some View {
        Group {
            if model.mainPane != nil {
                ReadingArea()
            } else if model.session != nil {
                ContentUnavailableView(
                    "No Files to Read", systemImage: "doc.text.magnifyingglass",
                    description: Text("This location contains no text files.")
                )
            } else {
                welcome
            }
        }
        .safeAreaInset(edge: .bottom) { StatusBar() }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(model.workspace?.name ?? "BS Display Code")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ReaderToolbar(model: model, panel: $panel, themeChoice: $themeChoice) }
    }

    private var welcome: some View {
        ContentUnavailableView {
            Label("Read a Project", systemImage: "book.closed")
        } description: {
            Text("Open a folder or clone a public Git repository.")
        } actions: {
            Button("Clone Repository") { isCloning = true }
                .buttonStyle(.borderedProminent)
            Button("Open Folder") { isChoosingFolder = true }
                .buttonStyle(.bordered)
        }
        .disabled(!model.isIdle)
    }
}
