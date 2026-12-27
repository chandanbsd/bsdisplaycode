import SwiftUI
import UniformTypeIdentifiers

/// One window: the library or the open workspace beside what is being read.
struct ReaderScreen: View {
    private let services: ReaderServices
    @AppStorage(ThemeChoice.storageKey) private var themeChoice = ThemeChoice.system
    @State private var model: ReaderModel
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var compactColumn = NavigationSplitViewColumn.sidebar
    @State private var orientation = UIInterfaceOrientation.unknown
    @State private var windowWidth: CGFloat = 0
    @State private var sidebarWidth: CGFloat = 0
    /// Whether the sidebar was closed to make room for the chat, and comes back after it.
    @State private var isSidebarClosedForChat = false
    @Environment(\.horizontalSizeClass) private var sizeClass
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
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if $0 > 0 { sidebarWidth = $0 } }
                // Last, because the column does not get its width through other modifiers.
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 360)
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
        .background {
            InterfaceOrientationReader { orientation = $0 }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onChange(of: chatRoom, makeRoomForChat)
        .onChange(of: columns) { if columns != .detailOnly { isSidebarClosedForChat = false } }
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
            if sizeClass == .compact { model.hideChat() }
        }
        .onChange(of: themeChoice, initial: true) { _, choice in choice.applyToWindows() }
    }

    // MARK: - Room for the chat

    /// What decides about the room. The sidebar is not part of it, so that the person can open it again at any time. It
    /// closes once a file was picked from it.
    private struct ChatRoom: Equatable {
        let isShown: Bool
        let isSideBySide: Bool
        let windowWidth: CGFloat
        let panes: [ReadingPane.ID?]
    }

    private var chatRoom: ChatRoom {
        ChatRoom(
            isShown: model.chat != nil, isSideBySide: isSideBySide, windowWidth: windowWidth,
            panes: [model.mainPane?.id, model.secondPane?.id]
        )
    }

    private var isSideBySide: Bool { model.isSplit && orientation.isLandscape }

    /// Closes the sidebar when the chat would not fit beside the code, and brings it back once there is room.
    private func makeRoomForChat() {
        guard sizeClass != .compact else { return }
        if model.chat == nil || ChatLayout.fits(in: windowWidth - sidebarWidth, isSideBySide: isSideBySide) {
            if isSidebarClosedForChat { columns = .all }
            isSidebarClosedForChat = false
        } else if columns != .detailOnly, ChatLayout.fits(in: windowWidth, isSideBySide: isSideBySide) {
            columns = .detailOnly
            isSidebarClosedForChat = true
        }
    }

    // MARK: - Columns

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
                ReadingArea(orientation: orientation)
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
