import SwiftUI
import UniformTypeIdentifiers

@main
struct CodeReaderApp: App {
    var body: some Scene {
        WindowGroup {
            ReaderScreen()
        }
    }
}

struct ReaderScreen: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ThemeChoice.storageKey) private var themeChoice = ThemeChoice.system
    @State private var model = ReaderModel()
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var importingFolder = false
    @State private var showingClone = false
    @State private var showingBranches = false
    @State private var cloneURL = ""
    @State private var removing: SavedRepository?
    @State private var markdownSource = false

    var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            sidebar
                .navigationSplitViewColumnWidth(min: 220, ideal: 270, max: 360)
        } detail: {
            detail
                .background(Color(uiColor: .systemBackground))
                .navigationTitle(model.workspace?.name ?? "Code Reader")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        themeMenu
                    }
                    if model.workspace != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            if model.canGoBack {
                                Button("Back", systemImage: "chevron.backward") {
                                    Task { await model.goBack() }
                                }
                                .accessibilityLabel("Back to previous source location")
                                .disabled(!model.canInteract)
                            }
                        }
                        if let saved = model.workspace?.repository {
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                repositoryControls(saved)
                            }
                        }
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .fileImporter(isPresented: $importingFolder, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                Task {
                    await model.openFolder(url)
                    if model.workspace != nil { compactColumn = .detail }
                }
            case .failure(let error):
                model.error = error.localizedDescription
            }
        }
        .sheet(isPresented: $showingClone) {
            cloneSheet
                .presentationSizing(.form)
        }
        .alert("Code Reader", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("OK", role: .cancel) { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
        .alert("Remove Repository?", isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), presenting: removing) { saved in
            Button("Remove", role: .destructive) {
                removing = nil
                Task { await model.remove(saved) }
            }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { saved in
            Text("The downloaded copy of \(saved.name) will be removed from this iPad.")
        }
        .task { await model.loadLibrary() }
        .onChange(of: themeChoice, initial: true) { _, choice in
            apply(choice)
        }
    }

    @ViewBuilder
    private var sidebar: some View {
        if let workspace = model.workspace {
            List {
                Section("Files") {
                    OutlineGroup(model.tree, children: \.children) { node in
                        if let file = node.file {
                            Button {
                                compactColumn = .detail
                                Task { await model.openFile(file) }
                            } label: {
                                Label(file.name, systemImage: file.isCSharp ? "chevron.left.forwardslash.chevron.right" : "doc.text")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(
                                model.page?.location.file == file ? Color.accentColor.opacity(0.14) : Color.clear
                            )
                            .accessibilityAddTraits(model.page?.location.file == file ? .isSelected : [])
                            .disabled(!model.canInteract)
                        } else {
                            Label(node.name, systemImage: "folder")
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle(workspace.name)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Library", systemImage: "books.vertical") {
                        model.showLibrary()
                        compactColumn = .sidebar
                    }
                    .disabled(!model.canInteract)
                }
            }
        } else {
            List {
                Section {
                    Button("Clone Repository", systemImage: "arrow.down.to.line") {
                        showingClone = true
                    }
                    Button("Open Folder", systemImage: "folder") {
                        importingFolder = true
                    }
                }
                .disabled(!model.canInteract)

                if !model.repositories.isEmpty {
                    Section("Downloaded") {
                        ForEach(model.repositories) { repository in
                            Button {
                                Task {
                                    await model.openRepository(repository)
                                    if model.workspace != nil { compactColumn = .detail }
                                }
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(repository.name)
                                        Text("\(repository.remote.host ?? "") · \(repository.branch)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "externaldrive")
                                }
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) { removing = repository }
                            }
                            .contextMenu {
                                Button("Remove Download", systemImage: "trash", role: .destructive) {
                                    removing = repository
                                }
                            }
                        }
                    }
                    .disabled(!model.canInteract)
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("Library")
        }
    }

    @ViewBuilder
    private var detail: some View {
        VStack(spacing: 0) {
            if let page = model.page {
                fileHeader(page)
                Divider()
                if page.location.file.isCSharp {
                    let theme = themeChoice.codeTheme(for: colorScheme)
                    CodeTextView(page: page, theme: theme) { offset in
                        Task { await model.goToDefinition(at: offset) }
                    }
                    .background(Color(uiColor: UIColor(rgb: theme.background)), ignoresSafeAreaEdges: .bottom)
                } else if markdownSource {
                    ScrollView {
                        Text(verbatim: page.source)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                    }
                } else {
                    MarkdownView(page: page, onLink: handleMarkdownLink)
                }
            } else if model.workspace != nil {
                ContentUnavailableView("No Source Files", systemImage: "doc.text.magnifyingglass", description: Text("This location contains no C# or Markdown documents."))
            } else {
                ContentUnavailableView {
                    Label("Read a Project", systemImage: "book.closed")
                } description: {
                    Text("Open a folder or clone a public Git repository.")
                } actions: {
                    Button("Clone Repository") { showingClone = true }
                        .buttonStyle(.borderedProminent)
                    Button("Open Folder") { importingFolder = true }
                        .buttonStyle(.bordered)
                }
                .disabled(!model.canInteract)
            }
        }
        .onChange(of: model.page?.location.file) { _, _ in markdownSource = false }
        .safeAreaInset(edge: .bottom) {
            if let work = model.work {
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text(work.rawValue)
                }
                .font(.footnote)
                .padding(.horizontal, 15)
                .padding(.vertical, 9)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 12)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func fileHeader(_ page: ReadingPage) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                fileTitle(page)
                Spacer()
                markdownPicker(page)
            }
            VStack(alignment: .leading, spacing: 8) {
                fileTitle(page)
                markdownPicker(page)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func fileTitle(_ page: ReadingPage) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(page.location.file.name)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                if !page.location.file.folder.isEmpty {
                    Text(page.location.file.folder)
                }
                if let repository = model.workspace?.repository {
                    Text(repository.revision.prefix(7))
                        .fontDesign(.monospaced)
                        .accessibilityLabel("Commit \(repository.revision.prefix(7))")
                    if let status = model.status { Text(status) }
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func markdownPicker(_ page: ReadingPage) -> some View {
        if !page.location.file.isCSharp {
            Picker("Markdown view", selection: $markdownSource) {
                Text("Source").tag(true)
                Text("Rendered").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(idealWidth: 166, maxWidth: 200)
        }
    }

    @ViewBuilder
    private func repositoryControls(_ saved: SavedRepository) -> some View {
        Button {
            showingBranches.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.triangle.branch")
                Text(saved.branch).lineLimit(1)
            }
        }
        .accessibilityLabel("Current branch \(saved.branch). Switch Branch")
        .disabled(!model.canInteract)
        .popover(isPresented: $showingBranches, arrowEdge: .top) {
            branchPicker(saved)
        }

        Button {
            Task { await model.pull() }
        } label: {
            Text("Pull")
        }
        .accessibilityLabel("Pull")
        .accessibilityHint("Update \(saved.branch) from the remote repository.")
        .disabled(!model.canInteract)
    }

    private func branchPicker(_ saved: SavedRepository) -> some View {
        NavigationStack {
            List {
                Section {
                    ForEach(model.branches, id: \.self) { branch in
                        Button {
                            showingBranches = false
                            Task { await model.selectBranch(branch) }
                        } label: {
                            HStack {
                                Text(branch)
                                Spacer()
                                if branch == saved.branch {
                                    Image(systemName: "checkmark")
                                        .accessibilityLabel("Current branch")
                                } else if saved.cachedRevisions[branch] != nil {
                                    Image(systemName: "externaldrive")
                                        .foregroundStyle(.secondary)
                                        .accessibilityLabel("Downloaded")
                                }
                            }
                        }
                        .disabled(!model.canInteract)
                    }
                }
                Section {
                    Button("Refresh Branches", systemImage: "arrow.clockwise") {
                        Task { await model.refreshBranches() }
                    }
                    .disabled(!model.canInteract)
                }
            }
            .navigationTitle("Branches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showingBranches = false }
                }
            }
        }
        .frame(idealWidth: 320, idealHeight: 340)
    }

    private var cloneSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://github.com/owner/repository.git", text: $cloneURL)
                        .accessibilityLabel("Repository URL")
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("HTTPS URL")
                } footer: {
                    Text("The repository must allow anonymous cloning. Its downloaded branches will be available offline.")
                }
            }
            .navigationTitle("Clone Repository")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingClone = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Clone") {
                        let input = cloneURL
                        cloneURL = ""
                        showingClone = false
                        Task {
                            await model.clone(input)
                            if model.workspace != nil { compactColumn = .detail }
                        }
                    }
                    .disabled(cloneURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var themeMenu: some View {
        Menu("Theme", systemImage: "paintpalette") {
            Picker("Theme", selection: $themeChoice) {
                ForEach(ThemeChoice.allCases) { choice in
                    Text(choice.title).tag(choice)
                }
            }
        }
    }

    // Set on the windows so sheets and popovers follow, and so System can take over again.
    private func apply(_ choice: ThemeChoice) {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            for window in scene.windows {
                window.overrideUserInterfaceStyle = choice.interfaceStyle
            }
        }
    }

    private func handleMarkdownLink(_ url: URL) {
        if url.scheme == "reader-doc", let workspace = model.workspace {
            if let target = workspace.files.first(where: { "/" + $0.path == url.path }) {
                Task { await model.openFile(target) }
            }
        } else if url.scheme == "https" || url.scheme == "http" || url.scheme == "mailto" {
            openURL(url)
        }
    }
}
