import Foundation
import Observation
import ReaderIntelligence

struct HighlightSpan: Decodable, Sendable {
    let offset: Int
    let length: Int
    let kind: String
    let link: Bool?

    /// The names the native C# library writes.
    private enum CodingKeys: String, CodingKey {
        case offset, length
        case kind = "role"
        case link = "isLink"
    }
}

struct Definition: Decodable, Sendable {
    let path: String?
    let offset: Int?
    let message: String?
    let external: ExternalCode?
    let waiver: DecompilingRequest?
}

enum DefinitionOutcome: Sendable {
    case found(ReadingLocation)
    case needsWaiver(DecompilingRequest)
}

struct ReadingLocation: Sendable {
    let file: SourceFile
    var offset: Int?
    var fragment: String?
}

struct ReadingPage: Identifiable, Sendable {
    let id = UUID()
    let location: ReadingLocation
    let source: String
    let highlights: [HighlightSpan]
    let markdown: MarkdownDocument?
}

@Observable @MainActor
final class ReadingPosition {
    var showsMarkdownSource = false
    var showsResourceSource = false
    @ObservationIgnored var text: TextAnchor?
    @ObservationIgnored var markdown: [String: Any]?

    struct TextAnchor {
        let character: Int
        let verticalOffset: CGFloat
    }
}

struct ReadingPane: Identifiable {
    let page: ReadingPage
    let position: ReadingPosition

    var id: ReadingPage.ID { page.id }
}

actor SourceReader {
    func read(_ location: ReadingLocation, in workspace: SourceWorkspace) throws -> ReadingPage {
        let source = try workspace.text(of: location.file)
        let highlights: [HighlightSpan]
        let markdown: MarkdownDocument?

        if location.file.isCSharp {
            if let buffer = reader_highlight(source) {
                defer { reader_free(buffer) }
                let data = Data(bytes: buffer, count: strlen(buffer))
                highlights = (try? JSONDecoder().decode([HighlightSpan].self, from: data)) ?? []
            } else {
                highlights = []
            }
            markdown = nil
        } else if location.file.isMarkdown {
            highlights = []
            if let buffer = reader_markdown(source) {
                defer { reader_dispose(buffer) }
                markdown = MarkdownDocument(html: String(cString: buffer))
            } else {
                markdown = nil
            }
            if let fragment = location.fragment, markdown?.anchors.contains(fragment) != true {
                throw ReaderError.message("The Markdown heading is unavailable.")
            }
        } else if let lang = location.file.language?.id {
            let spans = LanguageRegistry.builtIn.provider(for: lang)?.highlight(source: source, path: location.file.path)
                ?? ConfigHighlighter.highlight(source: source, language: lang)
            highlights = spans.map { HighlightSpan(offset: $0.offset, length: $0.length, kind: $0.kind, link: location.file.external == nil || lang == .java ? $0.link : nil) }
            markdown = nil
        } else {
            highlights = []
            markdown = nil
        }

        return ReadingPage(location: location, source: source, highlights: highlights, markdown: markdown)
    }

    func definition(at offset: Int, in file: SourceFile, workspace: SourceWorkspace) async throws -> DefinitionOutcome {
        guard let position = Int32(exactly: offset) else {
            throw ReaderError.message("There is no source definition at this position.")
        }
        let result = try await PackageDownloads.resolve(
            root: workspace.root.path, file: workspace.url(of: file).path, offset: position,
            decompiling: Decompiling.mode(for: workspace)
        )
        if let request = result.waiver { return .needsWaiver(request) }
        if let path = result.path, let offset = result.offset {
            if let external = result.external {
                return .found(ReadingLocation(file: SourceFile(path: path, external: external), offset: offset))
            }
            if let destination = workspace.files.first(where: { $0.path == path }) {
                return .found(ReadingLocation(file: destination, offset: offset))
            }
        }
        throw ReaderError.message(result.message ?? "There is no source definition at this position.")
    }
}

@Observable @MainActor
final class ReaderModel {
    enum Work: String {
        case javaSources = "Downloading Java sources"
        case opening = "Opening source"
        case cloning = "Cloning repository"
        case switching = "Switching branches"
        case pulling = "Pulling branch"
        case finding = "Finding definition"
        case refreshing = "Fetching branches"
        case removing = "Removing repository"
    }

    enum Packages: Equatable {
        case ready
        case downloading(finished: Int, total: Int)
        case incomplete([PackageDownloads.Failure])
    }

    private let library = RepositoryLibrary()
    private let reader = SourceReader()
    // Never publish an earlier repository's symbols into a new reading session.
    private var intelligence = WorkspaceIntelligence()
    @ObservationIgnored private var indexing: Task<Void, Never>?

    private func resetIndex() {
        indexing?.cancel()
        indexing = nil
        intelligence = WorkspaceIntelligence()
        javaRelationships = []
        javaFrameworks = []
        javaProjects = []
        javaFiles = [:]
        javaEntries = []
        candidates = nil
        externalFallback = nil
    }
    private var download: UUID?
    private var history: [(location: ReadingLocation, position: ReadingPosition)] = []
    private var secondHistory: [(location: ReadingLocation, position: ReadingPosition)] = []

    private(set) var repositories: [SavedRepository] = []
    private(set) var workspace: SourceWorkspace?
    private(set) var mainPane: ReadingPane?
    private(set) var secondPane: ReadingPane?
    private(set) var isSplit = false
    private(set) var tree: [FileNode] = []
    private(set) var branches: [String] = []
    private(set) var work: Work?
    private(set) var status: String?
    private(set) var packages = Packages.ready
    private(set) var javaRelationships: [JavaRelationship] = []
    private(set) var javaFrameworks: [String] = []
    private(set) var javaProjects: [JavaProject] = []
    private(set) var javaFiles: [String: SourceFile] = [:]
    private(set) var javaEntries: [NavigationTarget] = []
    private(set) var projectSummary = AppleProjectSummary()
    private(set) var detectedFrameworks: [FrameworkRulePack] = []
    private(set) var pythonSummary = PythonProjectSummary()
    private(set) var pythonDownload = PythonDownloadState.idle
    private let pythonSources = PythonExternalSources(
        cacheDirectory: PythonSourceCache.directory(), transport: URLSessionPythonTransport()
    )
    // This repository's answer to the decompiling waiver: nil until it has been asked.
    private(set) var decompiling: Bool?
    var waiver: DecompilingWaiver?
    var candidates: NavigationCandidates?
    var externalFallback: ExternalSymbolFallback?
    var error: String?

    var canGoBack: Bool { !history.isEmpty }
    var canGoBackInSecondPane: Bool { !secondHistory.isEmpty }
    var canInteract: Bool { work == nil }

    func isOpen(_ file: SourceFile) -> Bool {
        mainPane?.page.location.file == file || secondPane?.page.location.file == file
    }

    func toggleSplit() {
        guard canInteract, mainPane != nil else { return }
        if isSplit {
            closeSplit()
        } else {
            isSplit = true
        }
    }

    func makeMain() {
        guard canInteract, isSplit, let secondPane else { return }
        self.secondPane = mainPane
        mainPane = secondPane
        secondHistory.removeAll()
    }

    func loadLibrary() async {
        do {
            repositories = try await library.entries()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func showLibrary() {
        guard canInteract else { return }
        resetIndex()
        workspace = nil
        mainPane = nil
        closeSplit()
        tree = []
        branches = []
        history = []
        status = nil
        download = nil
        packages = .ready
        projectSummary = AppleProjectSummary()
        detectedFrameworks = []
        candidates = nil
        externalFallback = nil
        decompiling = nil
    }

    func openFolder(_ url: URL) async {
        await perform(.opening) {
            let folder = FolderAccess(url)
            let opened = try await Task.detached(priority: .userInitiated) {
                try SourceWorkspace.read(folder.url, origin: .folder(folder))
            }.value
            try await show(opened)
            branches = []
        }
    }

    func clone(_ url: String) async {
        await perform(.cloning) {
            let saved = try await library.clone(url)
            repositories = try await library.entries()
            try await showRepository(saved)
        }
    }

    func openRepository(_ saved: SavedRepository) async {
        await perform(.opening) {
            try await showRepository(saved)
        }
    }

    func remove(_ saved: SavedRepository) async {
        await perform(.removing) {
            try await library.remove(saved)
            Decompiling.forget(saved)
            repositories = try await library.entries()
        }
    }

    func refreshBranches() async {
        guard let saved = workspace?.repository else { return }
        await perform(.refreshing) {
            branches = try await library.availableBranches(for: saved, refresh: true)
        }
    }

    func selectBranch(_ branch: String) async {
        guard let saved = workspace?.repository, branch != saved.branch else { return }
        await perform(.switching) {
            let switched = try await library.select(branch, in: saved, pull: false)
            try await apply(switched)
            status = nil
        }
    }

    func pull() async {
        guard let saved = workspace?.repository else { return }
        await perform(.pulling) {
            let updated = try await library.select(saved.branch, in: saved, pull: true)
            if saved.revision == updated.revision {
                branches = try await library.availableBranches(for: updated, refresh: false)
                status = "Up to date"
                downloadPackages()
            } else {
                try await apply(updated)
                status = "Updated to \(updated.revision.prefix(7))"
            }
        }
    }

    func openFile(_ file: SourceFile, fragment: String? = nil) async {
        guard let workspace else { return }
        let current = isSplit ? secondPane : mainPane
        guard fragment != nil || current?.page.location.file != file else { return }
        await perform(.opening) {
            let location = ReadingLocation(file: file, fragment: fragment)
            let next = try await reader.read(location, in: workspace)
            showDestination(next)
        }
    }

    func openMarkdownLink(to url: URL, from id: ReadingPage.ID) async {
        guard canInteract, isVisible(id), let workspace else { return }
        guard let target = workspace.files.first(where: { "/" + $0.path == url.path }) else {
            if isSplit { error = "The Markdown link points to a file outside the available workspace." }
            return
        }
        let fragment = isSplit && target.isMarkdown
            ? URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment
            : nil
        await openFile(target, fragment: fragment)
    }

    func goToDefinition(at offset: Int, from pane: ReadingPane) async {
        guard let workspace, isVisible(pane.id) else { return }
        await perform(.finding) {
            let source = pane.page.location.file
            let destination: ReadingLocation
            if source.isCSharp {
                do {
                    switch try await reader.definition(at: offset, in: source, workspace: workspace) {
                    case .found(let location):
                        destination = location
                    case .needsWaiver(let request):
                        waiver = DecompilingWaiver(
                            repository: workspace.name, assembly: "\(request.assembly) \(request.version)",
                            offset: offset, pane: pane
                        )
                        return
                    }
                } catch {
                    guard case .downloading = packages else { throw error }
                    throw ReaderError.message(
                        "\(error.localizedDescription) Packages are still downloading, so try again when they finish."
                    )
                }
            } else {
                await indexing?.value
                let result = await intelligence.resolveWithContext(at: offset, in: source)
                switch result.outcome {
                case .resolved(let target):
                    guard let targetFile = javaFiles[target.filePath] ?? workspace.files.first(where: { $0.path == target.filePath }) else {
                        throw ReaderError.message("The destination '\(target.filePath)' is not in this workspace.")
                    }
                    destination = ReadingLocation(file: targetFile, offset: target.offset)
                case .ambiguous(let matches, let reason):
                    candidates = NavigationCandidates(
                        title: "Choose Destination",
                        reason: reason,
                        origin: ReadingLocation(file: source, offset: offset),
                        targets: matches
                    )
                    return
                case .unresolved(let reason):
                    if source.language?.id == .java, let name = result.referenceName,
                       let docs = JavaProject.jdkDocumentation(symbol: name, imports: result.imports, projects: javaProjects) {
                        externalFallback = docs
                        return
                    }
                    if source.language?.id == .python, let external = result.external {
                        switch await pythonSources.locate(external, fromFile: source.path, summary: pythonSummary) {
                        case .found(let location):
                            destination = ReadingLocation(
                                file: SourceFile(path: location.fileURL.path, external: ExternalCode(python: location)),
                                offset: location.offset
                            )
                        case .unavailable(let unavailable):
                            throw ReaderError.message(unavailable.reason)
                        }
                        break
                    }
                    if source.language?.id == .swift, let symbolName = result.referenceName {
                        if let spec = SwiftExternalSources.upstreamSource(for: symbolName) {
                            do {
                                destination = try await SwiftStdlibCache.fetchLocation(for: spec)
                                break
                            } catch {
                                externalFallback = SwiftExternalSources.fallback(
                                    for: symbolName,
                                    importedModules: result.imports,
                                    fetchFailureReason: error.localizedDescription
                                )
                                return
                            }
                        }
                        if result.imports.contains(where: { SwiftExternalSources.appleFrameworks.contains($0) }) {
                            externalFallback = SwiftExternalSources.fallback(
                                for: symbolName,
                                importedModules: result.imports
                            )
                            return
                        }
                    }
                    throw ReaderError.message(reason)
                }
            }
            let next = try await reader.read(destination, in: workspace)
            showDestination(next, from: ReadingLocation(file: source, offset: offset))
        }
    }

    /// Downloads every exactly pinned main dependency so its source reads offline.
    func downloadPythonDependencies() {
        guard pythonDownload != .running else { return }
        pythonDownload = .running
        let summary = pythonSummary
        Task {
            let failures = await pythonSources.prefetchPinnedDependencies(summary: summary)
            pythonDownload = .finished(failures: failures)
        }
    }

    /// Opens the function or class a `module:attribute` entry point in a manifest names.
    func openPythonEntryPoint(_ entry: PythonEntryPoint, manifest: String) async {
        guard let workspace, let manifestFile = workspace.files.first(where: { $0.path == manifest }) else { return }
        await perform(.finding) {
            await indexing?.value
            let resolution = await intelligence.resolveEntryPoint(entry, manifest: manifest)
            switch resolution.outcome {
            case .resolved(let target):
                guard let file = workspace.files.first(where: { $0.path == target.filePath }) else {
                    throw ReaderError.message("The destination '\(target.filePath)' is not in this workspace.")
                }
                showDestination(try await reader.read(ReadingLocation(file: file, offset: target.offset), in: workspace))
            case .ambiguous(let matches, let reason):
                candidates = NavigationCandidates(
                    title: "Choose Destination", reason: reason,
                    origin: ReadingLocation(file: manifestFile), targets: matches
                )
            case .unresolved(let reason):
                throw ReaderError.message(reason)
            }
        }
    }

    func openCandidate(_ target: NavigationTarget, from origin: ReadingLocation) async {
        guard let workspace,
              let file = javaFiles[target.filePath] ?? workspace.files.first(where: { $0.path == target.filePath }) else { return }
        await perform(.opening) {
            let next = try await reader.read(ReadingLocation(file: file, offset: target.offset), in: workspace)
            showDestination(next, from: origin)
        }
    }

    func fileOutline(for file: SourceFile) async -> [OutlineNode] {
        await indexing?.value
        return await intelligence.outline(for: file.path)
    }

    func searchSymbols(_ query: String) async -> [SymbolDeclaration] {
        await indexing?.value
        return await intelligence.searchSymbols(query: query)
    }

    func findReferences(to symbol: SymbolDeclaration) async -> [NavigationTarget] {
        await indexing?.value
        return await intelligence.findReferences(to: symbol)
    }

    func typeHierarchy(for declaration: SymbolDeclaration) async -> TypeHierarchy {
        await indexing?.value
        return await intelligence.typeHierarchy(for: declaration)
    }

    func callHierarchy(for declaration: SymbolDeclaration) async -> CallHierarchy {
        await indexing?.value
        return await intelligence.callHierarchy(for: declaration)
    }

    func allFrameworkRulePacks() async -> [FrameworkRulePack] {
        await intelligence.allRulePacks()
    }

    func importFrameworkRulePack(from data: Data) async throws {
        _ = try await intelligence.importRulePack(from: data)
        detectedFrameworks = await intelligence.frameworks()
    }

    func removeFrameworkRulePack(id: String) async throws {
        try await intelligence.removeRulePack(id: id)
        detectedFrameworks = await intelligence.frameworks()
    }

    // Records the answer to the waiver and goes where the person was going.
    func answer(_ waiver: DecompilingWaiver, accepted: Bool) async {
        allowDecompiling(accepted)
        await goToDefinition(at: waiver.offset, from: waiver.pane)
    }

    func allowDecompiling(_ allowed: Bool?) {
        guard let workspace else { return }
        Decompiling.record(allowed, for: workspace)
        decompiling = allowed
    }

    func goBack() async {
        guard !isSplit, let workspace, let previous = history.last else { return }
        await perform(.opening) {
            let next = try await reader.read(previous.location, in: workspace)
            history.removeLast()
            mainPane = ReadingPane(page: next, position: previous.position)
        }
    }

    func goBackInSecondPane() async {
        guard isSplit, let workspace, let previous = secondHistory.last else { return }
        await perform(.opening) {
            let next = try await reader.read(previous.location, in: workspace)
            secondHistory.removeLast()
            secondPane = ReadingPane(page: next, position: previous.position)
        }
    }

    // Runs beside everything else: the workspace stays readable while it downloads.
    func downloadPackages() {
        guard let workspace else { return }
        let id = UUID()
        download = id
        packages = .downloading(finished: 0, total: 0)
        Task {
            let failures = await PackageDownloads.restore(workspace) { finished, total in
                Task { @MainActor in
                    guard self.download == id else { return }
                    self.packages = .downloading(finished: finished, total: total)
                }
            }
            guard download == id else { return }
            download = nil
            packages = failures.isEmpty ? .ready : .incomplete(failures)
        }
    }

    private func isVisible(_ id: ReadingPage.ID) -> Bool {
        mainPane?.id == id || secondPane?.id == id
    }

    private func showDestination(_ page: ReadingPage, from origin: ReadingLocation? = nil) {
        let next = ReadingPane(page: page, position: ReadingPosition())
        if isSplit {
            if let previous = secondPane {
                secondHistory.append((previous.page.location, previous.position))
            }
            secondPane = next
        } else {
            if let previous = mainPane { history.append((origin ?? previous.page.location, previous.position)) }
            mainPane = next
        }
    }

    private func closeSplit() {
        isSplit = false
        secondPane = nil
        secondHistory.removeAll()
    }

    private func showRepository(_ saved: SavedRepository) async throws {
        let opened = try await library.open(saved)
        let available = try await library.availableBranches(for: saved, refresh: false)
        try await show(opened)
        branches = available
    }

    private func apply(_ saved: SavedRepository) async throws {
        let opened = try await library.open(saved)
        let available = try await library.availableBranches(for: saved, refresh: false)
        let preferred = mainPane?.page.location.file
        try await show(opened, preferred: preferred)
        branches = available
        repositories = try await library.entries()
    }

    private func show(_ opened: SourceWorkspace, preferred: SourceFile? = nil) async throws {
        let file = preferred.flatMap { source in opened.files.first(where: { $0 == source }) } ?? opened.firstFile
        let next: ReadingPage?
        if let file {
            next = try await reader.read(ReadingLocation(file: file), in: opened)
        } else {
            next = nil
        }

        resetIndex()
        workspace = opened
        decompiling = Decompiling.answer(for: opened)
        mainPane = next.map { ReadingPane(page: $0, position: ReadingPosition()) }
        closeSplit()
        tree = FileNode.tree(opened.files)
        history = []
        status = nil
        projectSummary = AppleProjectSummary()
        pythonSummary = PythonProjectSummary()
        pythonDownload = .idle
        detectedFrameworks = []
        downloadPackages()
        startIndexing(opened)
    }

    func downloadJava(_ dependency: JavaDependency) async {
        guard let workspace else { return }
        await perform(.javaSources) {
            try await JavaSources.download(dependency)
            startIndexing(workspace)
            await indexing?.value
        }
    }

    private func startIndexing(_ opened: SourceWorkspace) {
        indexing?.cancel()
        indexing = Task { [intelligence] in
            let summary = await intelligence.prepare(workspace: opened)
            let frameworks = await intelligence.frameworks()
            guard !Task.isCancelled, self.intelligence === intelligence else { return }
            let relationships = await intelligence.javaRelationships
            let javaFrameworks = await intelligence.javaFrameworks
            let projects = await intelligence.javaProjects
            let files = await intelligence.javaFiles
            let entries = await intelligence.javaEntries
            guard !Task.isCancelled, self.intelligence === intelligence else { return }
            self.javaRelationships = relationships
            self.javaFrameworks = javaFrameworks
            self.javaProjects = projects
            self.javaFiles = files
            self.javaEntries = entries
            self.projectSummary = summary
            self.pythonSummary = await intelligence.pythonProjectSummary()
            self.detectedFrameworks = frameworks
        }
    }

    private func perform(_ operation: Work, _ body: () async throws -> Void) async {
        guard work == nil else { return }
        work = operation
        defer { work = nil }
        do {
            try await body()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
