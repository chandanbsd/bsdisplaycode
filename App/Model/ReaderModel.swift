import Foundation
import Observation
import ReaderAssistant
import ReaderIntelligence

/// Places that fit a name equally well, for the person to choose from.
struct NavigationCandidates: Identifiable {
    let id = UUID()
    let reason: String
    let origin: ReadingLocation
    let targets: [NavigationTarget]
}

/// A definition that can only be decompiled, and where to go on once the person has answered.
struct DecompilingWaiver: Identifiable {
    let id = UUID()
    let workspaceName: String
    let assembly: String
    let offset: Int
    let pane: ReadingPane
}

/// The state of one window: the library, the open workspace and what its panes show.
///
/// Everything a person starts goes through `perform`, one thing at a time, so two taps never race for a pane.
@Observable @MainActor
final class ReaderModel {
    /// What the window is busy with, in the words shown for it.
    enum Activity: String {
        case opening = "Opening source"
        case cloning = "Cloning repository"
        case switching = "Switching branches"
        case pulling = "Pulling branch"
        case finding = "Finding definition"
        case refreshing = "Fetching branches"
        case removing = "Removing repository"
        case downloadingJavaSources = "Downloading Java sources"
    }

    private let services: ReaderServices
    private let reader: SourceReader

    private(set) var repositories: [SavedRepository] = []
    private(set) var session: WorkspaceSession?
    private(set) var activity: Activity?

    private var main = PaneHistory()
    /// The second pane, while the view is split. It is empty until something is opened in it.
    private var second: PaneHistory?

    var waiver: DecompilingWaiver?
    var candidates: NavigationCandidates?
    var documentation: ExternalSymbolFallback?
    var errorMessage: String?

    init(services: ReaderServices) {
        self.services = services
        reader = SourceReader(csharp: services.csharp)
    }

    var workspace: SourceWorkspace? { session?.workspace }
    var isIdle: Bool { activity == nil }

    private func perform(_ activity: Activity, _ operation: () async throws -> Void) async {
        guard isIdle else { return }
        self.activity = activity
        defer { self.activity = nil }
        do {
            try await operation()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Library

    func loadLibrary() async {
        do {
            try await services.library.removeUnfinishedClones()
            repositories = try await services.library.entries()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func showLibrary() {
        guard isIdle else { return }
        show(nil, page: nil)
    }

    func openFolder(_ url: URL) async {
        await perform(.opening) {
            let folder = FolderAccess(url)
            let workspace = try await Task.detached(priority: .userInitiated) { try SourceWorkspace.open(folder) }.value
            try await open(workspace)
        }
    }

    func clone(_ address: String) async {
        await perform(.cloning) {
            let saved = try await services.library.clone(address)
            repositories = try await services.library.entries()
            try await open(saved)
        }
    }

    func open(repository saved: SavedRepository) async {
        await perform(.opening) { try await open(saved) }
    }

    func remove(_ saved: SavedRepository) async {
        await perform(.removing) {
            try await services.library.remove(saved)
            DecompilingPermission.setAnswer(nil, for: saved.identity)
            WorkspaceIntelligence.discardIndex(ofWorkspace: saved.identity.key, in: StorageDirectory.indexes.url)
            services.assistant.setExcluded(false, saved.identity)
            try await services.conversations.deleteAll(of: saved.identity.key)
            repositories = try await services.library.entries()
        }
    }

    // MARK: - Branches

    func refreshBranches() async {
        guard let session, let saved = session.workspace.repository else { return }
        await perform(.refreshing) {
            try await services.library.fetch(saved)
            session.branches = try await services.library.branches(of: saved)
        }
    }

    func selectBranch(_ branch: String) async {
        guard let saved = workspace?.repository, branch != saved.branch else { return }
        await perform(.switching) { try await update(to: services.library.select(branch, in: saved)) }
    }

    func pull() async {
        guard let session, let saved = session.workspace.repository else { return }
        await perform(.pulling) {
            let updated = try await services.library.pull(saved)
            if updated.revision == saved.revision {
                session.branches = try await services.library.branches(of: updated)
                session.pullResult = "Up to date"
                session.downloadPackages()
            } else {
                try await update(to: updated)
                self.session?.pullResult = "Updated to \(updated.revision.prefix(7))"
            }
        }
    }

    /// Shows a repository's new branch or commit, and keeps the current file open if it still exists.
    private func update(to saved: SavedRepository) async throws {
        try await open(saved, keeping: main.pane?.file)
        repositories = try await services.library.entries()
    }

    // MARK: - Opening a workspace

    private func open(_ saved: SavedRepository, keeping file: SourceFile? = nil) async throws {
        let workspace = try await services.library.workspace(for: saved)
        try await open(workspace, branches: services.library.branches(of: saved), keeping: file)
    }

    private func open(
        _ workspace: SourceWorkspace, branches: [String] = [], keeping file: SourceFile? = nil
    ) async throws {
        // The first page is read before anything changes, so a workspace that fails to open leaves the last one.
        let first = file.flatMap { workspace.file(at: $0.path) } ?? workspace.firstFile
        let page = if let first { try await reader.read(ReadingLocation(file: first), in: workspace) } else { nil as ReadingPage? }
        show(WorkspaceSession(workspace, branches: branches, services: services), page: page)
        session?.start()
    }

    private func show(_ session: WorkspaceSession?, page: ReadingPage?) {
        if let session, let previous = self.session, previous.workspace.identity.key == session.workspace.identity.key {
            session.assistant.adopt(previous.assistant)
        }
        self.session?.close()
        self.session = session
        main.replace(with: page.map { ReadingPane(page: $0, position: ReadingPosition()) })
        second = nil
        waiver = nil
        candidates = nil
        documentation = nil
    }

    // MARK: - Panes

    var mainPane: ReadingPane? { main.pane }
    var secondPane: ReadingPane? { second?.pane }
    var isSplit: Bool { second != nil }
    var canGoBack: Bool { main.canGoBack && !isSplit }
    var canGoBackInSecondPane: Bool { second?.canGoBack ?? false }

    func isOpen(_ file: SourceFile) -> Bool {
        mainPane?.file == file || secondPane?.file == file
    }

    private func isVisible(_ id: ReadingPane.ID) -> Bool {
        mainPane?.id == id || secondPane?.id == id
    }

    func toggleSplit() {
        guard isIdle, mainPane != nil else { return }
        second = isSplit ? nil : PaneHistory()
        session?.assistant.isFromSecondPane = false
    }

    /// Swaps the panes. What was main becomes the second pane, with nowhere to go back to.
    func makeSecondPaneMain() {
        guard isIdle, let pane = secondPane else { return }
        let previous = mainPane
        main.replace(with: pane)
        second?.replace(with: previous)
        session?.assistant.isFromSecondPane.toggle()
    }

    func goBack() async {
        guard !isSplit, let session, let entry = main.entries.last else { return }
        await perform(.opening) {
            main.goBack(to: try await reader.read(entry.location, in: session.workspace))
        }
    }

    func goBackInSecondPane() async {
        guard let session, let entry = second?.entries.last else { return }
        await perform(.opening) {
            second?.goBack(to: try await reader.read(entry.location, in: session.workspace))
        }
    }

    /// Opens a location in the pane that navigation goes to: the second one while the view is split.
    private func show(_ location: ReadingLocation, from origin: ReadingLocation? = nil, in workspace: SourceWorkspace) async throws {
        let page = try await reader.read(location, in: workspace)
        if isSplit {
            // The chat covers the second pane when it was started from the first.
            if let assistant = session?.assistant, !assistant.isFromSecondPane { assistant.hide() }
            second?.show(page)
        } else {
            main.show(page, from: origin)
        }
    }

    // MARK: - Opening files

    func open(_ file: SourceFile, fragment: String? = nil) async {
        guard let workspace else { return }
        let current = isSplit ? secondPane : mainPane
        guard fragment != nil || current?.file != file else { return }
        await perform(.opening) { try await show(ReadingLocation(file: file, fragment: fragment), in: workspace) }
    }

    func openFile(at path: String) async {
        if let file = session?.file(at: path) { await open(file) }
    }

    /// Opens a place that was listed for the person to choose, such as a symbol or a reference.
    func open(_ target: NavigationTarget, from origin: ReadingLocation? = nil) async {
        guard let session, let file = session.file(at: target.filePath) else { return }
        await perform(.opening) {
            try await show(
                ReadingLocation(file: file, offset: target.offset), from: origin ?? mainPane?.page.location,
                in: session.workspace
            )
        }
    }

    /// Follows a link between Markdown files. Headings are followed only in the second pane, where the document that has
    /// the link stays in view.
    func openMarkdownLink(to url: URL, from id: ReadingPane.ID) async {
        guard isIdle, isVisible(id), let workspace else { return }
        guard let file = workspace.file(at: String(url.path(percentEncoded: false).dropFirst())) else {
            if isSplit { errorMessage = "The Markdown link points to a file outside the available workspace." }
            return
        }
        await open(file, fragment: isSplit && file.isMarkdown ? url.fragment(percentEncoded: false) : nil)
    }

    // MARK: - Asking a model

    /// The chat, while it is open and AI is on for this workspace.
    var chat: AssistantSession? { session.flatMap { $0.assistant.isVisible ? $0.assistant : nil } }

    /// Opens the chat about lines of a pane, or about its whole file.
    func ask(about lines: ClosedRange<Int>? = nil, selection: String? = nil, in pane: ReadingPane) {
        guard let assistant = session?.assistant, assistant.isAvailable, isVisible(pane.id) else { return }
        assistant.ask(
            about: lines, selection: selection, in: pane.page, isFromSecondPane: isSplit && secondPane?.id == pane.id
        )
    }

    /// Opens the file that the chat is about, at its code if that is still there, in the pane the chat leaves free.
    func showCode(of assistant: AssistantSession) async {
        guard let session, let file = assistant.file, !isOpen(file) else { return }
        await perform(.opening) {
            var location = ReadingLocation(file: file)
            if let lines = assistant.current?.subject.anchor?.locate(in: try session.workspace.text(of: file)) {
                let source = try session.workspace.text(of: file)
                location.offset = NumberedSource(source).lineStarts[lines.lowerBound - 1]
            }
            let page = try await reader.read(location, in: session.workspace)
            if isSplit, assistant.isFromSecondPane {
                second?.show(page)
            } else {
                main.show(page)
            }
        }
    }

    // MARK: - Following names

    func followName(at offset: Int, from pane: ReadingPane) async {
        guard let session, isVisible(pane.id) else { return }
        await perform(.finding) {
            let origin = ReadingLocation(file: pane.file, offset: offset)
            if pane.file.isCSharp {
                try await followCSharpName(at: offset, from: pane, in: session)
            } else {
                let destination = await session.intelligence.destination(at: offset, in: pane.file.path)
                try await show(destination, from: origin, in: session)
            }
        }
    }

    private func followCSharpName(at offset: Int, from pane: ReadingPane, in session: WorkspaceSession) async throws {
        // The lookup reads the file again, where another name may be at this offset by now.
        guard try await reader.isCurrent(pane.page, in: session.workspace) else {
            let page = try await reader.read(ReadingLocation(file: pane.file), in: session.workspace)
            if mainPane?.id == pane.id { main.refresh(with: page) }
            if secondPane?.id == pane.id { second?.refresh(with: page) }
            throw ReaderError("This file has changed and is now up to date. Tap the name again.")
        }
        do {
            switch try await services.csharp.definition(at: offset, in: pane.file, of: session.workspace) {
            case .found(let location):
                try await show(location, from: ReadingLocation(file: pane.file, offset: offset), in: session.workspace)
            case .needsWaiver(let assembly):
                waiver = DecompilingWaiver(
                    workspaceName: session.workspace.name, assembly: assembly, offset: offset, pane: pane
                )
            }
        } catch {
            guard case .downloading = session.packages else { throw error }
            throw ReaderError(
                "\(error.localizedDescription) Packages are still downloading, so try again when they finish."
            )
        }
    }

    /// Records the answer to the waiver and goes where the person was going.
    func answer(_ waiver: DecompilingWaiver, isAccepted: Bool) async {
        session?.allowsDecompiling = isAccepted
        await followName(at: waiver.offset, from: waiver.pane)
    }

    func open(_ entryPoint: PythonEntryPoint, in manifest: SourceFile) async {
        guard let session else { return }
        await perform(.finding) {
            let destination = await session.intelligence.destination(of: entryPoint, inManifest: manifest.path)
            try await show(destination, from: ReadingLocation(file: manifest), in: session)
        }
    }

    private func show(_ destination: Destination, from origin: ReadingLocation, in session: WorkspaceSession) async throws {
        switch destination {
        case .source(let target):
            guard let file = session.file(at: target.filePath) else {
                throw ReaderError("The destination '\(target.filePath)' is not in this workspace.")
            }
            try await show(ReadingLocation(file: file, offset: target.offset), from: origin, in: session.workspace)
        case .library(let location):
            let file = SourceFile(path: location.fileURL.path, external: ExternalCode(location))
            try await show(ReadingLocation(file: file, offset: location.offset), from: origin, in: session.workspace)
        case .candidates(let targets, let reason):
            candidates = NavigationCandidates(reason: reason, origin: origin, targets: targets)
        case .documentation(let fallback):
            documentation = fallback
        case .unavailable(let reason):
            throw ReaderError(reason)
        }
    }

    // MARK: - Java sources and framework rules

    func downloadJavaSources(_ release: JavaRelease) async {
        guard let session else { return }
        await perform(.downloadingJavaSources) { try await session.downloadJavaSources(release) }
    }

    func frameworkRulePacks() async -> [FrameworkRulePack] {
        await services.rules.packs
    }

    func importFrameworkRulePack(from data: Data) async throws {
        try await services.rules.importPack(from: data)
        await session?.updateFrameworks()
    }

    func removeFrameworkRulePack(_ pack: FrameworkRulePack) async throws {
        try await services.rules.removePack(id: pack.id)
        await session?.updateFrameworks()
    }
}
