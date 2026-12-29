import SwiftUI

/// A sheet that a toolbar button opens. The screen shows it and not the button, because a button that has moved into
/// the overflow menu has nothing to show a sheet from.
enum ReaderPanel: Identifiable, Hashable {
    case rules
    case symbols
    case outline(SourceFile)
    case settings

    var id: Self { self }
}

/// The buttons above the reading area.
struct ReaderToolbar: ToolbarContent {
    let model: ReaderModel
    @Binding var panel: ReaderPanel?
    @Binding var themeChoice: ThemeChoice

    var body: some ToolbarContent {
        // First of the buttons on the right, because the last ones move into a menu when there is little room.
        if model.mainPane != nil, model.session?.assistant.isAvailable == true {
            ToolbarItem(placement: .topBarTrailing) {
                let isShown = model.chat != nil
                Button(isShown ? "Hide Chat" : "Chat", systemImage: isShown ? "bubble.right.fill" : "bubble.right") { model.toggleChat() }
            }
        }
        if model.canGoBack {
            ToolbarItem(placement: .topBarLeading) {
                Button("Back", systemImage: "chevron.backward") { Task { await model.goBack() } }
                    .accessibilityLabel("Back to previous source location")
                    .disabled(!model.isIdle)
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button("Rules", systemImage: "square.stack.3d.up") { panel = .rules }
            DecompilingMenu(session: model.session)
            Menu("Theme", systemImage: "paintpalette") {
                Picker("Theme", selection: $themeChoice) {
                    ForEach(ThemeChoice.allCases) { Text($0.title).tag($0) }
                }
            }
            Button("Settings", systemImage: "gearshape") { panel = .settings }
        }
        if let pane = model.mainPane {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if pane.file.hasOutline {
                    Button("Outline", systemImage: "list.bullet.indent") { panel = .outline(pane.file) }
                        .disabled(!model.isIdle)
                }
                Button("Symbols", systemImage: "magnifyingglass") { panel = .symbols }
                    .disabled(!model.isIdle)
                Button(model.isSplit ? "Close Split View" : "Split View", systemImage: "rectangle.split.2x1") {
                    model.toggleSplit()
                }
                .disabled(!model.isIdle)
            }
        }
        if let session = model.session, let repository = session.workspace.repository {
            ToolbarItemGroup(placement: .topBarTrailing) {
                BranchButton(session: session, repository: repository)
                Button { Task { await model.pull() } } label: { Text("Pull") }
                    .accessibilityHint("Update \(repository.branch) from the remote repository.")
                    .disabled(!model.isIdle)
            }
        }
    }
}

private struct BranchButton: View {
    let session: WorkspaceSession
    let repository: SavedRepository
    @Environment(ReaderModel.self) private var model
    @State private var isPresented = false

    var body: some View {
        Button { isPresented = true } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch")
                Text(repository.branch).lineLimit(1)
            }
        }
        .accessibilityLabel("Current branch \(repository.branch). Switch Branch")
        .disabled(!model.isIdle)
        .popover(isPresented: $isPresented, arrowEdge: .top) {
            BranchPicker(session: session, repository: repository)
        }
    }
}

/// The app-wide switch for decompiling, and the answer for the open workspace.
private struct DecompilingMenu: View {
    let session: WorkspaceSession?
    @AppStorage(DecompilingPermission.settingKey) private var decompilesExternalCode = true

    var body: some View {
        Menu("Decompiling", systemImage: "curlybraces") {
            Toggle("Decompile External Code", isOn: $decompilesExternalCode)
            if let session {
                @Bindable var session = session
                Section(session.workspace.repository == nil ? "This Folder" : "This Repository") {
                    Picker("Decompiling", selection: $session.allowsDecompiling) {
                        Text("Ask Before Decompiling").tag(Bool?.none)
                        Text("Allowed").tag(Bool?.some(true))
                        Text("Not Allowed").tag(Bool?.some(false))
                    }
                    .pickerStyle(.inline)
                }
            }
        }
    }
}
