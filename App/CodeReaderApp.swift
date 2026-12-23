import SwiftUI
import UniformTypeIdentifiers
import ReaderIntelligence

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
    @AppStorage(Decompiling.settingKey) private var decompilesExternalCode = true
    @State private var model = ReaderModel()
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var compactColumn: NavigationSplitViewColumn = .sidebar
    @State private var importingFolder = false
    @State private var showingClone = false
    @State private var showingBranches = false
    @State private var showingFailures = false
    @State private var showingSymbolSearch = false
    @State private var showingOutline = false
    @State private var showingFrameworkRules = false
    @State private var selectedSymbolDetails: SymbolDeclaration?
    @State private var symbolQuery = ""
    @State private var symbolResults: [SymbolDeclaration] = []
    @State private var outlineNodes: [OutlineNode] = []
    @State private var cloneURL = ""
    @State private var removing: SavedRepository?
    @State private var orientation = UIInterfaceOrientation.unknown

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
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Rules", systemImage: "square.stack.3d.up") {
                            showingFrameworkRules = true
                        }
                        decompilingMenu
                        themeMenu
                    }
                    if model.workspace != nil {
                        ToolbarItem(placement: .topBarLeading) {
                            if !model.isSplit, model.canGoBack {
                                Button("Back", systemImage: "chevron.backward") {
                                    Task { await model.goBack() }
                                }
                                .accessibilityLabel("Back to previous source location")
                                .disabled(!model.canInteract)
                            }
                        }
                        if model.mainPane != nil {
                            ToolbarItemGroup(placement: .topBarTrailing) {
                                if model.mainPane?.page.location.file.external == nil,
                                   model.mainPane?.page.location.file.language?.capabilities.contains(.fileOutline) == true {
                                    Button("Outline", systemImage: "list.bullet.indent") {
                                        outlineNodes = []
                                        showingOutline = true
                                        Task {
                                            if let file = model.mainPane?.page.location.file {
                                                outlineNodes = await model.fileOutline(for: file)
                                            }
                                        }
                                    }
                                    .disabled(!model.canInteract)
                                }
                                Button("Symbols", systemImage: "magnifyingglass") {
                                    symbolResults = []
                                    symbolQuery = ""
                                    showingSymbolSearch = true
                                }
                                .disabled(!model.canInteract)
                                Button(
                                    model.isSplit ? "Close Split View" : "Split View",
                                    systemImage: "rectangle.split.2x1"
                                ) {
                                    model.toggleSplit()
                                }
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
        .alert("Decompile Libraries?", isPresented: Binding(
            get: { model.waiver != nil },
            set: { if !$0 { model.waiver = nil } }
        ), presenting: model.waiver) { waiver in
            Button("I Accept") {
                model.waiver = nil
                Task { await model.answer(waiver, accepted: true) }
            }
            Button("Don't Decompile", role: .cancel) {
                model.waiver = nil
                Task { await model.answer(waiver, accepted: false) }
            }
        } message: { waiver in
            Text(Decompiling.waiverText(for: waiver))
        }
        .sheet(item: $model.externalFallback) { fallback in
            NavigationStack {
                List {
                    Section {
                        Text(fallback.reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if !fallback.documentationLinks.isEmpty {
                        Section("Official Documentation") {
                            ForEach(fallback.documentationLinks) { link in
                                Button {
                                    openURL(link.url)
                                } label: {
                                    Label(link.title, systemImage: "safari")
                                }
                            }
                        }
                    }
                }
                .navigationTitle(fallback.symbolName)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { model.externalFallback = nil }
                    }
                }
            }
            .presentationSizing(.form)
        }
        .sheet(item: $model.candidates) { candidates in
            NavigationStack {
                List {
                    Section {
                        Text(candidates.reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Section("Candidates") {
                        ForEach(candidates.targets) { target in
                            Button {
                                model.candidates = nil
                                Task { await model.openCandidate(target, from: candidates.origin) }
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(target.title)
                                        Text(target.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: target.symbolKind.systemImageName)
                                }
                            }
                        }
                    }
                }
                .navigationTitle(candidates.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { model.candidates = nil }
                    }
                }
            }
            .presentationSizing(.form)
        }
        .sheet(isPresented: $showingSymbolSearch) {
            NavigationStack {
                List(symbolResults) { symbol in
                    Button {
                        showingSymbolSearch = false
                        let target = NavigationTarget(declaration: symbol)
                        if let current = model.mainPane?.page.location {
                            Task { await model.openCandidate(target, from: current) }
                        }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(symbol.name)
                                Text("\(symbol.filePath):\(symbol.range.line)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: symbol.kind.systemImageName)
                        }
                    }
                }
                .searchable(text: $symbolQuery, prompt: "Search workspace symbols")
                .task(id: symbolQuery) {
                    let matches = await model.searchSymbols(symbolQuery)
                    if !Task.isCancelled { symbolResults = matches }
                }
                .navigationTitle("Symbols")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showingSymbolSearch = false }
                    }
                }
            }
            .presentationSizing(.form)
        }
        .sheet(isPresented: $showingFrameworkRules) {
            FrameworkRulesView(model: model)
        }
        .sheet(item: $selectedSymbolDetails) { symbol in
            if let origin = model.mainPane?.page.location {
                SymbolDetailsView(symbol: symbol, model: model, origin: origin)
            }
        }
        .popover(isPresented: $showingOutline) {
            NavigationStack {
                List(outlineNodes) { node in
                    OutlineRow(
                        node: node,
                        onSelect: { decl in
                            showingOutline = false
                            let target = NavigationTarget(declaration: decl)
                            if let current = model.mainPane?.page.location {
                                Task { await model.openCandidate(target, from: current) }
                            }
                        },
                        onInspect: { decl in
                            showingOutline = false
                            selectedSymbolDetails = decl
                        }
                    )
                }
                .navigationTitle("Outline")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { showingOutline = false }
                    }
                }
            }
            .frame(idealWidth: 320, idealHeight: 380)
        }
        .task { await model.loadLibrary() }
        .onChange(of: themeChoice, initial: true) { _, choice in
            apply(choice)
        }
    }

    private func dependencyRow(_ dependency: PythonDependency, manifest: String) -> some View {
        let pin = model.pythonSummary.pin(for: dependency.name, forFile: manifest)
        let detail: String
        switch pin {
        case .pinned(let version, _): detail = version
        case .conflicting(let versions): detail = "conflicting: \(versions.joined(separator: ", "))"
        case .notPinned: detail = dependency.source != nil ? "direct reference" : "not pinned"
        }
        return Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(dependency.displayName)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "cube")
        }
        .font(.subheadline)
    }

    @ViewBuilder
    private var sidebar: some View {
        if let workspace = model.workspace {
            List {
                if !model.javaProjects.isEmpty || !model.javaEntries.isEmpty || !model.javaRelationships.isEmpty || !model.javaFrameworks.isEmpty {
                    JavaProjectSection(model: model, workspace: workspace)
                }
                if !model.projectSummary.isEmpty {
                    Section("Project") {
                        ForEach(model.projectSummary.xcodeProjects, id: \.filePath) { project in
                            ForEach(project.targets) { target in
                                Label(target.name, systemImage: "hammer")
                                    .font(.subheadline)
                            }
                        }
                        ForEach(model.projectSummary.schemes, id: \.self) { scheme in
                            Label(scheme, systemImage: "slider.horizontal.3")
                                .font(.subheadline)
                        }
                        ForEach(model.projectSummary.packagePins) { pin in
                            Label {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(pin.identity)
                                    if let version = pin.version ?? pin.branch {
                                        Text(version)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } icon: {
                                Image(systemName: "shippingbox")
                            }
                            .font(.subheadline)
                        }
                        ForEach(model.projectSummary.cocoaPods) { pod in
                            Label(pod.version.map { "\(pod.name) (\($0))" } ?? pod.name, systemImage: "shippingbox")
                                .font(.subheadline)
                        }
                        ForEach(model.projectSummary.swiftPackages, id: \.filePath) { pkg in
                            Button {
                                if let file = workspace.files.first(where: { $0.path == pkg.filePath }) {
                                    compactColumn = .detail
                                    Task { await model.openFile(file) }
                                }
                            } label: {
                                Label(pkg.name ?? "Package.swift", systemImage: "swift")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(model.projectSummary.workspaceReferences, id: \.self) { ref in
                            Label(ref, systemImage: "folder")
                                .font(.subheadline)
                        }
                        ForEach(model.projectSummary.xcconfigs, id: \.filePath) { cfg in
                            Button {
                                if let file = workspace.files.first(where: { $0.path == cfg.filePath }) {
                                    compactColumn = .detail
                                    Task { await model.openFile(file) }
                                }
                            } label: {
                                Label((cfg.filePath as NSString).lastPathComponent, systemImage: "gearshape")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !model.pythonSummary.isEmpty {
                    Section("Python") {
                        ForEach(model.pythonSummary.projects) { project in
                            Button {
                                if let file = workspace.files.first(where: { $0.path == project.filePath }) {
                                    compactColumn = .detail
                                    Task { await model.openFile(file) }
                                }
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(project.name ?? (project.filePath as NSString).lastPathComponent)
                                        Text([project.manager.rawValue, project.version, project.requiresPython.map { "Python \($0)" }]
                                            .compactMap { $0 }.joined(separator: " · "))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                } icon: {
                                    Image(systemName: "shippingbox")
                                }
                                .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                            ForEach(project.entryPoints) { entry in
                                Button {
                                    Task { await model.openPythonEntryPoint(entry, manifest: project.filePath) }
                                } label: {
                                    Label {
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(entry.name)
                                            Text(entry.target)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    } icon: {
                                        Image(systemName: "play")
                                    }
                                    .font(.subheadline)
                                }
                                .buttonStyle(.plain)
                            }
                            ForEach(project.dependencies.filter { $0.group == "main" }) { dependency in
                                dependencyRow(dependency, manifest: project.filePath)
                            }
                        }
                        if model.pythonSummary.projects.contains(where: { !$0.dependencies.isEmpty }) {
                            Button {
                                model.downloadPythonDependencies()
                            } label: {
                                Label {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text("Download Dependency Sources")
                                        switch model.pythonDownload {
                                        case .idle:
                                            Text("Pinned versions, for offline reading")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        case .running:
                                            Text("Downloading…")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        case .finished(let failures):
                                            Text(failures.isEmpty ? "Downloaded" : "Could not download: \(failures.keys.sorted().joined(separator: ", "))")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                } icon: {
                                    Image(systemName: "arrow.down.circle")
                                }
                                .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                            .disabled(model.pythonDownload == .running)
                        }
                        ForEach(model.pythonSummary.requirementsFiles) { file in
                            Button {
                                if let target = workspace.files.first(where: { $0.path == file.filePath }) {
                                    compactColumn = .detail
                                    Task { await model.openFile(target) }
                                }
                            } label: {
                                Label("\((file.filePath as NSString).lastPathComponent) (\(file.requirements.count))", systemImage: "list.bullet")
                                    .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !model.detectedFrameworks.isEmpty {
                    Section("Frameworks") {
                        ForEach(model.detectedFrameworks) { pack in
                            Label(pack.displayName, systemImage: "square.stack.3d.up")
                                .font(.subheadline)
                        }
                    }
                }
                Section("Files") {
                    OutlineGroup(model.tree, children: \.children) { node in
                        if let file = node.file {
                            Button {
                                compactColumn = .detail
                                Task { await model.openFile(file) }
                            } label: {
                                Label(file.name, systemImage: file.language?.symbolImageName ?? "doc.text")
                                    .lineLimit(1)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(
                                model.isOpen(file) ? Color.accentColor.opacity(0.14) : Color.clear
                            )
                            .accessibilityAddTraits(model.isOpen(file) ? .isSelected : [])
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
            if let main = model.mainPane {
                readingArea(main)
            } else if model.workspace != nil {
                ContentUnavailableView("No Source Files", systemImage: "doc.text.magnifyingglass", description: Text("This location contains no supported source, project, or Markdown documents."))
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
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                if let work = model.work {
                    statusCapsule {
                        ProgressView().controlSize(.small)
                        Text(work.rawValue)
                    }
                }
                packageStatus
            }
        }
    }

    @ViewBuilder
    private var packageStatus: some View {
        switch model.packages {
        case .downloading(let finished, let total) where total > 0:
            statusCapsule {
                ProgressView().controlSize(.small)
                Text("Downloading packages \(finished) of \(total)")
                    .monospacedDigit()
            }
        case .incomplete(let failures):
            Button {
                showingFailures = true
            } label: {
                statusCapsule {
                    Image(systemName: "exclamationmark.triangle")
                    Text(failures.count == 1 ? "1 download failed" : "\(failures.count) downloads failed")
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showingFailures) {
                failureList(failures)
            }
        default:
            EmptyView()
        }
    }

    private func statusCapsule(@ViewBuilder content: () -> some View) -> some View {
        HStack(spacing: 9, content: content)
            .font(.footnote)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 12)
            .accessibilityElement(children: .combine)
    }

    private func failureList(_ failures: [PackageDownloads.Failure]) -> some View {
        NavigationStack {
            List(failures) { failure in
                VStack(alignment: .leading, spacing: 3) {
                    Text(failure.name)
                    Text(failure.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .navigationTitle("Not Downloaded")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showingFailures = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Try Again") {
                        showingFailures = false
                        model.downloadPackages()
                    }
                }
            }
        }
        .frame(idealWidth: 380, idealHeight: 340)
    }

    private func readingArea(_ main: ReadingPane) -> some View {
        GeometryReader { geometry in
            let landscape = orientation == .unknown
                ? geometry.size.width > geometry.size.height
                : orientation.isLandscape
            let split = model.isSplit
            let second = model.secondPane
            let width = split && landscape ? geometry.size.width / 2 : geometry.size.width
            let height = split && !landscape ? geometry.size.height / 2 : geometry.size.height
            let layout = landscape ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))

            layout {
                ForEach([main, second].compactMap { $0 }) { pane in
                    readingPane(pane, isSecond: pane.id == second?.id)
                        .frame(width: width, height: height)
                        .clipped()
                }
                if split && second == nil {
                    Label("Open a file or follow a link", systemImage: "doc.text.magnifyingglass")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(width: width, height: height)
                }
            }
            .overlay {
                if split {
                    Rectangle()
                        .fill(Color(uiColor: .separator))
                        .frame(width: landscape ? 1 : nil, height: landscape ? nil : 1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background {
                ReaderOrientation { orientation = $0 }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func readingPane(_ pane: ReadingPane, isSecond: Bool) -> some View {
        VStack(spacing: 0) {
            fileHeader(pane, isSecond: isSecond)
            Divider()
            if pane.page.location.file.isMarkdown {
                if pane.position.showsMarkdownSource {
                    let theme = themeChoice.codeTheme(for: colorScheme)
                    CodeTextView(pane: pane, theme: theme) { offset in
                        Task { await model.goToDefinition(at: offset, from: pane) }
                    }
                } else {
                    MarkdownView(pane: pane, routesLocalLinks: model.isSplit) { url in
                        handleMarkdownLink(url, from: pane.id)
                    }
                }
            } else if supportsResourcePreview(pane.page.location.file), !pane.position.showsResourceSource, let workspace = model.workspace {
                ResourcePreviewView(pane: pane, workspace: workspace)
            } else {
                let theme = themeChoice.codeTheme(for: colorScheme)
                CodeTextView(pane: pane, theme: theme) { offset in
                    Task { await model.goToDefinition(at: offset, from: pane) }
                }
            }
        }
    }

    private func fileHeader(_ pane: ReadingPane, isSecond: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                fileTitle(pane.page, isMain: model.isSplit && !isSecond)
                Spacer(minLength: 0)
                markdownPicker(pane)
                if isSecond { secondPaneControls }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    fileTitle(pane.page, isMain: model.isSplit && !isSecond)
                    Spacer(minLength: 0)
                    if isSecond { secondPaneControls }
                }
                markdownPicker(pane)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func fileTitle(_ page: ReadingPage, isMain: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(page.location.file.name)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 6) {
                if isMain { Text("Main").fontWeight(.semibold) }
                if let external = page.location.file.external {
                    Text(external.title).fontWeight(.semibold)
                    Text("\(external.assembly) \(external.version)")
                } else {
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
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .lineLimit(1)
    }

    private func supportsResourcePreview(_ file: SourceFile) -> Bool {
        file.language?.capabilities.contains(.resourcePreview) == true
    }

    @ViewBuilder
    private func markdownPicker(_ pane: ReadingPane) -> some View {
        if pane.page.location.file.isMarkdown {
            @Bindable var position = pane.position
            Picker("Markdown view", selection: $position.showsMarkdownSource) {
                Text("Source").tag(true)
                Text("Rendered").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(idealWidth: 166, maxWidth: 200)
        } else if supportsResourcePreview(pane.page.location.file) {
            @Bindable var position = pane.position
            Picker("Resource view", selection: $position.showsResourceSource) {
                Text("Source").tag(true)
                Text("Preview").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(idealWidth: 166, maxWidth: 200)
        }
    }

    private var secondPaneControls: some View {
        HStack(spacing: 12) {
            Button("Back", systemImage: "chevron.backward") {
                Task { await model.goBackInSecondPane() }
            }
            .labelStyle(.iconOnly)
            .accessibilityLabel("Back in second pane")
            .disabled(!model.canInteract || !model.canGoBackInSecondPane)

            Button("Make Main", systemImage: "arrow.left.arrow.right") {
                model.makeMain()
            }
            .disabled(!model.canInteract)
        }
        .buttonStyle(.borderless)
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

    private var decompilingMenu: some View {
        Menu("Decompiling", systemImage: "curlybraces") {
            Toggle("Decompile External Code", isOn: $decompilesExternalCode)
            if let workspace = model.workspace {
                Section(workspace.repository != nil ? "This Repository" : "This Folder") {
                    Picker("Decompiling", selection: Binding(
                        get: { model.decompiling },
                        set: { model.allowDecompiling($0) }
                    )) {
                        Text("Ask Before Decompiling").tag(Bool?.none)
                        Text("Allowed").tag(Bool?.some(true))
                        Text("Not Allowed").tag(Bool?.some(false))
                    }
                    .pickerStyle(.inline)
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

    private func handleMarkdownLink(_ url: URL, from pane: ReadingPage.ID) {
        if url.scheme == "reader-doc", url.host == "source" {
            Task { await model.openMarkdownLink(to: url, from: pane) }
        } else if url.scheme == "https" || url.scheme == "http" || url.scheme == "mailto" {
            openURL(url)
        }
    }
}

private struct OutlineRow: View {
    let node: OutlineNode
    let onSelect: (SymbolDeclaration) -> Void
    let onInspect: (SymbolDeclaration) -> Void

    var body: some View {
        if node.children.isEmpty {
            rowLabel
        } else {
            DisclosureGroup {
                ForEach(node.children) { child in
                    OutlineRow(node: child, onSelect: onSelect, onInspect: onInspect)
                }
            } label: {
                rowLabel
            }
        }
    }

    private var rowLabel: some View {
        HStack {
            Button {
                onSelect(node.declaration)
            } label: {
                Label(node.declaration.name, systemImage: node.declaration.kind.systemImageName)
            }
            .buttonStyle(.plain)
            Spacer()
            Button("Details", systemImage: "info.circle") {
                onInspect(node.declaration)
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
    }
}

private struct ReaderOrientation: UIViewRepresentable {
    let onChange: (UIInterfaceOrientation) -> Void

    func makeUIView(context: Context) -> OrientationView { OrientationView() }

    func updateUIView(_ view: OrientationView, context: Context) {
        view.onChange = onChange
        view.setNeedsLayout()
    }

    final class OrientationView: UIView {
        var onChange: ((UIInterfaceOrientation) -> Void)?
        private var orientation = UIInterfaceOrientation.unknown

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reportOrientation()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            reportOrientation()
        }

        private func reportOrientation() {
            guard let scene = window?.windowScene else { return }
            let current: UIInterfaceOrientation
            if #available(iOS 26, *) {
                current = scene.effectiveGeometry.interfaceOrientation
            } else {
                current = scene.interfaceOrientation
            }
            guard current != orientation else { return }
            orientation = current
            Task { @MainActor [weak self] in
                guard self?.orientation == current else { return }
                self?.onChange?(current)
            }
        }
    }
}
