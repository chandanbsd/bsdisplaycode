import Foundation

public struct PythonUnavailable: Hashable, Sendable {
    public enum Cause: String, Hashable, Sendable {
        case noPythonVersion
        case notPinned
        case conflictingPins
        case unknownModule
        case offline
        case notFound
        case integrity
        case unsupported
    }

    public let cause: Cause
    /// A sentence that says what is missing and what would fix it.
    public let reason: String
}

public enum PythonSourceLookup: Hashable, Sendable {
    case found(LibraryLocation)
    case unavailable(PythonUnavailable)
}

// MARK: - Sources

/// Finds the pinned, downloaded source for a name that leaves the workspace.
///
/// Standard-library names open CPython source where Python source exists and a typeshed stub for builtins
/// and C extensions. Dependency names open the exact version the project pins, downloaded from PyPI,
/// checked against the published SHA-256 and unpacked as text. Downloads are kept in `directory`, so they
/// stay readable without a connection. Nothing is imported or run, and downloaded code is never executed.
public actor PythonSourceStore {
    private static let maxSourceFileBytes = 8 << 20
    private static let maxLibraryFiles = 20_000
    /// How many files one lookup may load while it follows imports.
    private static let maxLoadsPerLookup = 48
    private static let maxHandoffs = 3

    private let cache: URL
    private let transport: any SourceTransport
    private let packages: PythonPackageStore
    private var treeIndexes: [String: WorkspaceIndex] = [:]
    private var loadedFiles: [String: Set<String>] = [:]
    private var missingFiles: Set<String> = []
    private var restoredMissing: Set<String> = []

    public init(directory: URL, transport: any SourceTransport) {
        self.cache = directory
        self.transport = transport
        packages = PythonPackageStore(directory: directory, transport: transport)
    }

    // MARK: Locate

    public func locate(
        _ external: ExternalSymbolReference, fromFile file: String, summary: PythonProjectSummary
    ) async -> PythonSourceLookup {
        await locate(dotted: external.dotted, fromFile: file, summary: summary, depth: 0)
    }

    private func locate(
        dotted: String, fromFile file: String, summary: PythonProjectSummary, depth: Int
    ) async -> PythonSourceLookup {
        guard let top = dotted.split(separator: ".").first.map(String.init) else {
            return .unavailable(PythonUnavailable(cause: .notFound, reason: "There is no name to look up."))
        }

        // A declared dependency outranks a standard-library module of the same name.
        let candidates = PythonDistributionNames.candidates(forImport: dotted)
        if let distribution = candidates.first(where: { summary.declares($0) }) {
            return await locateDependency(
                distribution: distribution, dotted: dotted, fromFile: file, summary: summary, depth: depth
            )
        }
        if top == "builtins" || PythonStdlibModules.names.contains(top) {
            return await locateStandardLibrary(dotted: dotted, fromFile: file, summary: summary)
        }
        return .unavailable(PythonUnavailable(
            cause: .unknownModule,
            reason: "'\(top)' is not in this workspace, the Python standard library or a dependency this project declares, so there is no source to open."
        ))
    }

    // MARK: Standard library

    private func locateStandardLibrary(
        dotted: String, fromFile file: String, summary: PythonProjectSummary
    ) async -> PythonSourceLookup {
        var failure: PythonUnavailable?
        var versionNote: String?
        let selection = PythonVersionSelection.select(from: summary.statedPythonVersion(forFile: file))

        // `builtins` and typeshed's private modules exist only as stubs.
        let stubOnly = dotted.hasPrefix("builtins") || dotted.hasPrefix("_typeshed")
        if stubOnly {
            versionNote = nil
        } else if case .source(let ref, let version, let note) = selection {
            let tree = PythonLibraryTree.cpython(ref: ref, version: version, note: note)
            switch await resolve(dotted: dotted, in: tree) {
            case .found(let location): return .found(location)
            case .unavailable(let reason): failure = reason
            }
        } else if case .unavailable(let reason) = selection {
            versionNote = reason
            failure = PythonUnavailable(cause: .noPythonVersion, reason: reason)
        }

        switch await resolve(dotted: dotted, in: .typeshed(note: versionNote.map {
            "No CPython source was opened. \($0)"
        })) {
        case .found(let location): return .found(location)
        case .unavailable(let reason):
            // A missing Python version is the more useful thing to say when nothing could be opened.
            return .unavailable(failure?.cause == .noPythonVersion ? failure! : (failure?.cause == .offline ? failure! : reason))
        }
    }

    // MARK: Dependencies

    private func locateDependency(
        distribution: String, dotted: String, fromFile file: String, summary: PythonProjectSummary, depth: Int
    ) async -> PythonSourceLookup {
        switch summary.pin(for: distribution, forFile: file) {
        case .notPinned:
            return .unavailable(PythonUnavailable(
                cause: .notPinned,
                reason: "'\(distribution)' is declared but not pinned to one version, so no source is opened. Pin it in a lock file or with `==` in a requirements file to read it here."
            ))
        case .conflicting(let versions):
            return .unavailable(PythonUnavailable(
                cause: .conflictingPins,
                reason: "Projects in this workspace pin '\(distribution)' to different versions (\(versions.joined(separator: ", "))), and this file is in none of them, so no source is opened."
            ))
        case .pinned(let version, _):
            let release: PythonPackageRelease
            do {
                release = try await packages.release(distribution: distribution, version: version)
            } catch let error as PythonPackageError {
                return .unavailable(error.unavailable)
            } catch {
                return .unavailable(PythonUnavailable(
                    cause: .offline,
                    reason: "'\(distribution)' \(version) could not be downloaded: \(error.localizedDescription). Sources already downloaded stay readable offline."
                ))
            }
            let tree = PythonLibraryTree.dependency(release)
            let outcome = await resolve(dotted: dotted, in: tree)
            // The package may hand off to another declared dependency, such as `requests` to `urllib3`.
            if case .unavailable = outcome, depth < Self.maxHandoffs, let next = await handoff(dotted: dotted, in: tree),
               next.split(separator: ".").first != dotted.split(separator: ".").first {
                return await locate(dotted: next, fromFile: file, summary: summary, depth: depth + 1)
            }
            return outcome
        }
    }

    private func handoff(dotted: String, in tree: PythonLibraryTree) async -> String? {
        let index = await indexFor(tree)
        return await index.pythonResolver.resolveDotted(dotted).external?.dotted
    }

    // MARK: Resolution in one tree

    /// Resolves `dotted` against a tree, loading the modules it needs one at a time.
    private func resolve(dotted: String, in tree: PythonLibraryTree) async -> PythonSourceLookup {
        let index = await indexFor(tree)
        var lastNetworkFailure = false
        for _ in 0..<Self.maxLoadsPerLookup {
            let resolution = await index.pythonResolver.resolveDotted(dotted)
            switch resolution.outcome {
            case .resolved(let target):
                return .found(location(for: target, in: tree, note: tree.note))
            case .ambiguous(let targets, _):
                // Platform and version branches define a name more than once. The first is shown, and the
                // header says so, instead of leaving the reader with a list of library files.
                if let first = targets.first {
                    let extra = "\(targets.count) definitions match (platform or version branches); this is the first."
                    return .found(location(for: first, in: tree, note: [tree.note, extra].compactMap { $0 }.joined(separator: " ")))
                }
            case .unresolved:
                break
            }
            guard let next = resolution.external?.dotted else { break }
            switch await loadModule(containing: next, into: tree, index: index) {
            case .loaded: continue
            case .absent: break
            case .offline: lastNetworkFailure = true
            }
            break
        }
        if lastNetworkFailure {
            return .unavailable(PythonUnavailable(
                cause: .offline,
                reason: "\(tree.displayName) source for '\(dotted)' is not downloaded yet and there is no connection. Connect once to download it. It stays readable offline afterwards."
            ))
        }
        return .unavailable(PythonUnavailable(
            cause: .notFound,
            reason: "'\(dotted)' was not found in \(tree.displayName)."
        ))
    }

    private enum LoadResult { case loaded, absent, offline }

    /// Loads the first file that exists for the longest module prefix of `dotted`.
    private func loadModule(containing dotted: String, into tree: PythonLibraryTree, index: WorkspaceIndex) async -> LoadResult {
        let parts = dotted.split(separator: ".").map(String.init)
        var sawOffline = false
        for end in stride(from: parts.count, through: 1, by: -1) {
            for relative in tree.candidatePaths(forModule: parts[0..<end].joined(separator: ".")) {
                restoreMissing(for: tree)
                let key = "\(tree.id)/\(relative)"
                if loadedFiles[tree.id]?.contains(relative) == true || missingFiles.contains(key) { continue }
                switch await read(relative, in: tree) {
                case .text(let text):
                    let provider = PythonLanguageProvider()
                    await index.insert(provider.index(
                        source: text, path: relative, contentHash: ContentHash.hex(of: text)
                    ))
                    loadedFiles[tree.id, default: []].insert(relative)
                    return .loaded
                case .missing:
                    missingFiles.insert(key)
                    persistMissing(for: tree)
                case .offline:
                    sawOffline = true
                }
            }
        }
        return sawOffline ? .offline : .absent
    }

    private enum ReadResult { case text(String), missing, offline }

    /// Files the pinned source does not have never appear later, so they are remembered across launches
    /// and a reopened session does not ask the network about them again.
    private func missingListURL(for tree: PythonLibraryTree) -> URL {
        tree.localURL(for: ".missing.json", cache: cache)
    }

    private func restoreMissing(for tree: PythonLibraryTree) {
        guard restoredMissing.insert(tree.id).inserted,
              let data = try? Data(contentsOf: missingListURL(for: tree)),
              let paths = try? JSONDecoder().decode([String].self, from: data) else { return }
        for path in paths { missingFiles.insert("\(tree.id)/\(path)") }
    }

    private func persistMissing(for tree: PythonLibraryTree) {
        guard tree.hasRemote else { return }
        let prefix = "\(tree.id)/"
        let paths = missingFiles.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }.sorted()
        let url = missingListURL(for: tree)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(paths).write(to: url, options: .atomic)
    }

    private func read(_ relative: String, in tree: PythonLibraryTree) async -> ReadResult {
        let local = tree.localURL(for: relative, cache: cache)
        if let text = try? String(contentsOf: local, encoding: .utf8) { return .text(text) }
        guard let remote = tree.remoteURL(for: relative) else { return .missing }
        do {
            let response = try await transport.get(remote, maxBytes: Self.maxSourceFileBytes)
            if response.status == 404 { return .missing }
            guard response.isSuccess, let text = String(data: response.data, encoding: .utf8) else {
                return .offline
            }
            try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            try response.data.write(to: local, options: .atomic)
            return .text(text)
        } catch {
            return .offline
        }
    }

    private func indexFor(_ tree: PythonLibraryTree) async -> WorkspaceIndex {
        if let existing = treeIndexes[tree.id] { return existing }
        let index = WorkspaceIndex(capacity: Self.maxLibraryFiles)
        await index.setPythonScope(.library(roots: tree.importRoots))
        // Another lookup may have created it while this one was configuring.
        if let existing = treeIndexes[tree.id] { return existing }
        treeIndexes[tree.id] = index
        return index
    }

    private func location(for target: NavigationTarget, in tree: PythonLibraryTree, note: String?) -> LibraryLocation {
        LibraryLocation(
            fileURL: tree.localURL(for: target.filePath, cache: cache), offset: target.offset,
            kind: tree.kind, packageName: tree.packageName, version: tree.version, license: tree.license, note: note
        )
    }

    // MARK: Downloading ahead

    /// Downloads every distinct, exactly pinned registry dependency the summary declares. Returns the
    /// failures by distribution name. Packages that are already on the device are skipped.
    public func prefetchPinnedDependencies(summary: PythonProjectSummary) async -> [String: String] {
        var failures: [String: String] = [:]
        var seen = Set<String>()
        for project in summary.projects {
            for dependency in project.mainDependencies {
                guard case .pinned(let version, _) = summary.pin(for: dependency.name, forFile: project.filePath),
                      seen.insert("\(dependency.name)@\(version)").inserted else { continue }
                do {
                    _ = try await packages.release(distribution: dependency.name, version: version)
                } catch {
                    failures[dependency.name] = (error as? PythonPackageError)?.unavailable.reason ?? error.localizedDescription
                }
            }
        }
        return failures
    }
}
