import Foundation
import Observation

struct HighlightSpan: Decodable, Sendable {
    let offset: Int
    let length: Int
    let kind: String
    let link: Bool?
}

struct Definition: Decodable, Sendable {
    let path: String?
    let offset: Int?
    let message: String?
}

struct ReadingLocation: Sendable {
    let file: SourceFile
    var offset: Int?
}

struct ReadingPage: Identifiable, Sendable {
    let id = UUID()
    let location: ReadingLocation
    let source: String
    let highlights: [HighlightSpan]
    let html: String?
}

actor SourceReader {
    func read(_ location: ReadingLocation, in workspace: SourceWorkspace) throws -> ReadingPage {
        let source = try workspace.text(of: location.file)
        let highlights: [HighlightSpan]
        let html: String?

        if location.file.isCSharp {
            if let buffer = reader_highlight(source) {
                defer { reader_free(buffer) }
                let data = Data(bytes: buffer, count: strlen(buffer))
                highlights = (try? JSONDecoder().decode([HighlightSpan].self, from: data)) ?? []
            } else {
                highlights = []
            }
            html = nil
        } else {
            highlights = []
            if let buffer = reader_markdown(source) {
                defer { reader_dispose(buffer) }
                html = String(cString: buffer)
            } else {
                html = nil
            }
        }

        return ReadingPage(location: location, source: source, highlights: highlights, html: html)
    }

    func definition(at offset: Int, in file: SourceFile, workspace: SourceWorkspace) throws -> ReadingLocation {
        guard let referenceDirectory = Bundle.main.url(forResource: "DotNetReference", withExtension: nil),
              let position = Int32(exactly: offset),
              let buffer = reader_resolve(
                workspace.root.path, workspace.root.appending(path: file.path).path,
                referenceDirectory.path, position
              ) else {
            throw ReaderError.message("The C# reference assemblies are unavailable.")
        }

        defer { reader_free(buffer) }
        let data = Data(bytes: buffer, count: strlen(buffer))
        let result = try JSONDecoder().decode(Definition.self, from: data)
        guard let path = result.path, let offset = result.offset,
              let destination = workspace.files.first(where: { $0.path == path }) else {
            throw ReaderError.message(result.message ?? "There is no source definition at this position.")
        }
        return ReadingLocation(file: destination, offset: offset)
    }
}

@Observable @MainActor
final class ReaderModel {
    enum Work: String {
        case opening = "Opening source"
        case cloning = "Cloning repository"
        case switching = "Switching branches"
        case pulling = "Pulling branch"
        case finding = "Finding definition"
        case refreshing = "Fetching branches"
        case removing = "Removing repository"
    }

    private let library = RepositoryLibrary()
    private let reader = SourceReader()
    private var history: [ReadingLocation] = []

    private(set) var repositories: [SavedRepository] = []
    private(set) var workspace: SourceWorkspace?
    private(set) var page: ReadingPage?
    private(set) var tree: [FileNode] = []
    private(set) var branches: [String] = []
    private(set) var work: Work?
    private(set) var status: String?
    var error: String?

    var canGoBack: Bool { !history.isEmpty }
    var canInteract: Bool { work == nil }

    func loadLibrary() async {
        do {
            repositories = try await library.entries()
        } catch {
            self.error = error.localizedDescription
        }
    }

    func showLibrary() {
        guard canInteract else { return }
        workspace = nil
        page = nil
        tree = []
        branches = []
        history = []
        status = nil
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
            } else {
                try await apply(updated)
                status = "Updated to \(updated.revision.prefix(7))"
            }
        }
    }

    func openFile(_ file: SourceFile) async {
        guard let workspace, page?.location.file != file else { return }
        await perform(.opening) {
            let next = try await reader.read(ReadingLocation(file: file), in: workspace)
            if let previous = page?.location { history.append(previous) }
            page = next
        }
    }

    func goToDefinition(at offset: Int) async {
        guard let workspace, let source = page?.location.file else { return }
        await perform(.finding) {
            let destination = try await reader.definition(at: offset, in: source, workspace: workspace)
            let next = try await reader.read(destination, in: workspace)
            history.append(ReadingLocation(file: source, offset: offset))
            page = next
        }
    }

    func goBack() async {
        guard let workspace, let previous = history.last else { return }
        await perform(.opening) {
            let next = try await reader.read(previous, in: workspace)
            history.removeLast()
            page = next
        }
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
        let preferred = page?.location.file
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

        workspace = opened
        page = next
        tree = FileNode.tree(opened.files)
        history = []
        status = nil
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
