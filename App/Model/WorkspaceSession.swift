import Foundation
import Observation
import ReaderIntelligence

/// One open workspace and everything known about it.
///
/// Work that goes on in the background, such as indexing and downloads, reports to the session it was started for. When
/// another workspace opens it gets its own session, so a late result can never show up in the wrong one.
@Observable @MainActor
final class WorkspaceSession {
    enum PackageStatus: Equatable {
        case ready
        case downloading(finished: Int, total: Int)
        case incomplete([CSharpAnalyzer.DownloadFailure])
    }

    enum PythonDownload: Equatable {
        case idle
        case running
        case finished(failures: [String: String])
    }

    let workspace: SourceWorkspace
    let fileTree: [FileNode]
    let intelligence: WorkspaceIntelligence
    private let csharp: CSharpAnalyzer

    private(set) var overview = ProjectOverview()
    private(set) var packages = PackageStatus.ready
    private(set) var pythonDownload = PythonDownload.idle
    var branches: [String] = []
    /// What the last pull did, such as `Up to date`.
    var pullResult: String?

    /// The answer to the decompiling waiver: `nil` until it has been asked.
    var allowsDecompiling: Bool? {
        didSet { DecompilingPermission.setAnswer(allowsDecompiling, for: workspace.identity) }
    }

    @ObservationIgnored private var background: [Task<Void, Never>] = []

    init(_ workspace: SourceWorkspace, branches: [String] = [], services: ReaderServices) {
        self.workspace = workspace
        self.branches = branches
        fileTree = FileNode.tree(of: workspace.files)
        intelligence = services.intelligence(for: workspace)
        csharp = services.csharp
        allowsDecompiling = DecompilingPermission.answer(for: workspace.identity)
    }

    /// Starts indexing, and downloading what C# projects refer to. The workspace can be read meanwhile.
    func start() {
        downloadPackages()
        background.append(Task { [weak self, intelligence] in
            if let overview = await intelligence.prepare() { self?.overview = overview }
        })
    }

    /// Stops background work whose result nobody will see.
    func close() {
        background.forEach { $0.cancel() }
        background.removeAll()
    }

    func file(at path: String) -> SourceFile? {
        if let release = overview.java.libraryFiles[path] { return SourceFile(path: path, external: ExternalCode(release)) }
        return workspace.file(at: path)
    }

    // MARK: - Downloads

    func downloadPackages() {
        if case .downloading = packages { return }
        packages = .downloading(finished: 0, total: 0)
        background.append(Task { [weak self, csharp, workspace] in
            let failures = await csharp.downloadPackages(for: workspace) { finished, total in
                Task { @MainActor in self?.reportPackages(finished: finished, total: total) }
            }
            self?.packages = failures.isEmpty ? .ready : .incomplete(failures)
        })
    }

    /// Progress arrives on other threads and can be late, so a step back or one after the end is ignored.
    private func reportPackages(finished: Int, total: Int) {
        guard case .downloading(let current, let known) = packages, finished >= current, total >= known else { return }
        packages = .downloading(finished: finished, total: total)
    }

    /// Downloads every exactly pinned Python dependency, so its source can be read offline.
    func downloadPythonDependencies() {
        guard pythonDownload != .running else { return }
        pythonDownload = .running
        background.append(Task { [weak self, intelligence] in
            let failures = await intelligence.downloadPythonDependencies()
            self?.pythonDownload = .finished(failures: failures)
        })
    }

    func downloadJavaSources(_ release: JavaRelease) async throws {
        if let overview = try await intelligence.downloadJavaSources(release) { self.overview = overview }
    }

    func updateFrameworks() async {
        overview = overview.withFrameworks(await intelligence.frameworks())
    }
}
