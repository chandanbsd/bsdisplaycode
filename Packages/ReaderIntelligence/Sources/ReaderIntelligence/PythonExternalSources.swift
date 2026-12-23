import CryptoKit
import Foundation

// MARK: - Transport and results

public struct PythonSourceResponse: Sendable {
    public let status: Int
    public let data: Data

    public init(status: Int, data: Data) {
        self.status = status
        self.data = data
    }
}

/// Fetches bytes over the network. The app supplies `URLSession`. Tests supply fixtures.
public protocol PythonSourceTransport: Sendable {
    func get(_ url: URL, maxBytes: Int) async throws -> PythonSourceResponse
}

public enum PythonSourceKind: String, Hashable, Codable, Sendable {
    /// Implementation: CPython's `Lib/` or a package's own files.
    case source
    /// Declarations only: a typeshed stub.
    case interface
}

/// Where a name outside the workspace opens, and what the reader is looking at.
public struct PythonExternalLocation: Hashable, Sendable {
    public let fileURL: URL
    public let offset: Int
    public let line: Int
    public let kind: PythonSourceKind
    /// `CPython`, `typeshed` or a distribution name.
    public let packageName: String
    public let version: String
    public let license: String
    /// Anything the reader should know about how this was chosen.
    public let note: String?
}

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

public enum PythonExternalOutcome: Hashable, Sendable {
    case found(PythonExternalLocation)
    case unavailable(PythonUnavailable)
}

// MARK: - Sources

/// Finds the pinned, downloaded source for a name that leaves the workspace.
///
/// Standard-library names open CPython source where Python source exists and a typeshed stub for builtins
/// and C extensions. Dependency names open the exact version the project pins, downloaded from PyPI,
/// checked against the published SHA-256 and unpacked as text. Downloads are cached under `cache`, so they
/// stay readable without a connection. Nothing is imported or run, and downloaded code is never executed.
public actor PythonExternalSources {
    public static let maxDownloadBytes = 120 << 20

    private let cache: URL
    private let transport: PythonSourceTransport
    private var treeIndexes: [String: WorkspaceIndex] = [:]
    private var loadedFiles: [String: Set<String>] = [:]
    private var missingFiles: Set<String> = []
    private var restoredMissing: Set<String> = []
    private var downloads: [String: Task<DependencyRelease, Error>] = [:]

    public init(cacheDirectory: URL, transport: PythonSourceTransport) {
        self.cache = cacheDirectory
        self.transport = transport
    }

    // MARK: Locate

    public func locate(
        _ external: ExternalSymbolReference, fromFile file: String, summary: PythonProjectSummary
    ) async -> PythonExternalOutcome {
        await locate(dotted: external.dotted, fromFile: file, summary: summary, depth: 0)
    }

    private func locate(
        dotted: String, fromFile file: String, summary: PythonProjectSummary, depth: Int
    ) async -> PythonExternalOutcome {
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
    ) async -> PythonExternalOutcome {
        var failure: PythonUnavailable?
        var versionNote: String?
        let selection = PythonVersionSelection.select(from: summary.statedPythonVersion(forFile: file))

        // `builtins` and typeshed's private modules exist only as stubs.
        let stubOnly = dotted.hasPrefix("builtins") || dotted.hasPrefix("_typeshed")
        if stubOnly {
            versionNote = nil
        } else if case .source(let ref, let version, let note) = selection {
            let tree = LibraryTree.cpython(ref: ref, version: version, note: note)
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
    ) async -> PythonExternalOutcome {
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
            let release: DependencyRelease
            do {
                release = try await ensureDependency(distribution: distribution, version: version)
            } catch let error as DependencyError {
                return .unavailable(error.unavailable)
            } catch {
                return .unavailable(PythonUnavailable(
                    cause: .offline,
                    reason: "'\(distribution)' \(version) could not be downloaded: \(error.localizedDescription). Sources already downloaded stay readable offline."
                ))
            }
            let tree = LibraryTree.dependency(release)
            let outcome = await resolve(dotted: dotted, in: tree)
            // The package may hand off to another declared dependency, such as `requests` to `urllib3`.
            if case .unavailable = outcome, depth < 3, let next = await handoff(dotted: dotted, in: tree),
               next.split(separator: ".").first != dotted.split(separator: ".").first {
                return await locate(dotted: next, fromFile: file, summary: summary, depth: depth + 1)
            }
            return outcome
        }
    }

    private func handoff(dotted: String, in tree: LibraryTree) async -> String? {
        let index = await indexFor(tree)
        return await index.resolvePythonDotted(dotted).external?.dotted
    }

    // MARK: Resolution in one tree

    /// Resolves `dotted` against a tree, loading the modules it needs one at a time.
    private func resolve(dotted: String, in tree: LibraryTree) async -> PythonExternalOutcome {
        let index = await indexFor(tree)
        var lastNetworkFailure = false
        for _ in 0..<48 {
            let resolution = await index.resolvePythonDotted(dotted)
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
    private func loadModule(containing dotted: String, into tree: LibraryTree, index: WorkspaceIndex) async -> LoadResult {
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
                    await index.upsert(provider.index(
                        source: text, path: relative, contentHash: WorkspaceIndex.contentHash(of: text)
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
    private func missingListURL(for tree: LibraryTree) -> URL {
        tree.localURL(for: ".missing.json", cache: cache)
    }

    private func restoreMissing(for tree: LibraryTree) {
        guard restoredMissing.insert(tree.id).inserted,
              let data = try? Data(contentsOf: missingListURL(for: tree)),
              let paths = try? JSONDecoder().decode([String].self, from: data) else { return }
        for path in paths { missingFiles.insert("\(tree.id)/\(path)") }
    }

    private func persistMissing(for tree: LibraryTree) {
        guard tree.hasRemote else { return }
        let prefix = "\(tree.id)/"
        let paths = missingFiles.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }.sorted()
        let url = missingListURL(for: tree)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(paths).write(to: url, options: .atomic)
    }

    private func read(_ relative: String, in tree: LibraryTree) async -> ReadResult {
        let local = tree.localURL(for: relative, cache: cache)
        if let text = try? String(contentsOf: local, encoding: .utf8) { return .text(text) }
        guard let remote = tree.remoteURL(for: relative) else { return .missing }
        do {
            let response = try await transport.get(remote, maxBytes: 8 << 20)
            if response.status == 404 { return .missing }
            guard (200..<300).contains(response.status), let text = String(data: response.data, encoding: .utf8) else {
                return .offline
            }
            try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
            try response.data.write(to: local, options: .atomic)
            return .text(text)
        } catch {
            return .offline
        }
    }

    private func indexFor(_ tree: LibraryTree) async -> WorkspaceIndex {
        if let existing = treeIndexes[tree.id] { return existing }
        let index = WorkspaceIndex(maxCachedFiles: 20_000)
        await index.setPythonImportRoots(tree.importRoots)
        await index.setPythonLibraryMode(true)
        // Another lookup may have created it while this one was configuring.
        if let existing = treeIndexes[tree.id] { return existing }
        treeIndexes[tree.id] = index
        return index
    }

    private func location(for target: NavigationTarget, in tree: LibraryTree, note: String?) -> PythonExternalLocation {
        PythonExternalLocation(
            fileURL: tree.localURL(for: target.filePath, cache: cache), offset: target.offset, line: target.line,
            kind: tree.kind, packageName: tree.packageName, version: tree.version, license: tree.license, note: note
        )
    }

    // MARK: Dependency download

    struct DependencyRelease: Hashable, Sendable {
        let distribution: String
        let version: String
        let license: String
        let directory: URL
    }

    enum DependencyError: Error {
        case notFound(String)
        case integrity(String)
        case unsupported(String)

        var unavailable: PythonUnavailable {
            switch self {
            case .notFound(let message): PythonUnavailable(cause: .notFound, reason: message)
            case .integrity(let message): PythonUnavailable(cause: .integrity, reason: message)
            case .unsupported(let message): PythonUnavailable(cause: .unsupported, reason: message)
            }
        }
    }

    private struct DownloadMetadata: Codable {
        let license: String
        let filename: String
        let sha256: String
    }

    /// Downloads and unpacks one release unless it is already cached. Concurrent requests share one download.
    func ensureDependency(distribution: String, version: String) async throws -> DependencyRelease {
        let key = "\(distribution)@\(version)"
        if let running = downloads[key] { return try await running.value }
        let directory = cache.appending(path: "deps/\(distribution)/\(Self.safeComponent(version))", directoryHint: .isDirectory)
        let marker = directory.appending(path: ".complete")
        if let data = try? Data(contentsOf: marker), let meta = try? JSONDecoder().decode(DownloadMetadata.self, from: data) {
            return DependencyRelease(distribution: distribution, version: version, license: meta.license, directory: directory)
        }
        let task = Task { [transport] in
            try await Self.download(distribution: distribution, version: version, into: directory, transport: transport)
        }
        downloads[key] = task
        defer { downloads[key] = nil }
        return try await task.value
    }

    /// Whether a release is already on the device.
    public func isDownloaded(distribution: String, version: String) -> Bool {
        let marker = cache.appending(path: "deps/\(PythonPackageName.normalize(distribution))/\(Self.safeComponent(version))/.complete")
        return FileManager.default.fileExists(atPath: marker.path)
    }

    /// Downloads every distinct, exactly pinned registry dependency the summary declares. Returns the
    /// failures by distribution name. Packages that are already on the device are skipped.
    public func prefetchPinnedDependencies(summary: PythonProjectSummary) async -> [String: String] {
        var failures: [String: String] = [:]
        var seen = Set<String>()
        for project in summary.projects {
            for dependency in project.dependencies where dependency.group == "main" {
                guard case .pinned(let version, _) = summary.pin(for: dependency.name, forFile: project.filePath),
                      seen.insert("\(dependency.name)@\(version)").inserted else { continue }
                do {
                    _ = try await ensureDependency(distribution: dependency.name, version: version)
                } catch {
                    failures[dependency.name] = (error as? DependencyError)?.unavailable.reason ?? error.localizedDescription
                }
            }
        }
        return failures
    }

    static func safeComponent(_ text: String) -> String {
        String(text.map { $0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_" || $0 == "+" ? $0 : "_" })
    }

    struct PyPIRelease: Decodable {
        struct Info: Decodable {
            let license: String?
            let license_expression: String?
            let classifiers: [String]?
        }

        struct File: Decodable {
            struct Digests: Decodable { let sha256: String? }
            let filename: String
            let packagetype: String
            let url: String
            let size: Int?
            let digests: Digests?
        }

        let info: Info
        let urls: [File]
    }

    private static func download(
        distribution: String, version: String, into directory: URL, transport: PythonSourceTransport
    ) async throws -> DependencyRelease {
        let encodedVersion = version.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? version
        guard let metadataURL = URL(string: "https://pypi.org/pypi/\(distribution)/\(encodedVersion)/json") else {
            throw DependencyError.notFound("'\(distribution)' is not a valid package name.")
        }
        let metadataResponse = try await transport.get(metadataURL, maxBytes: 8 << 20)
        if metadataResponse.status == 404 {
            throw DependencyError.notFound("PyPI has no release \(version) of '\(distribution)'.")
        }
        guard (200..<300).contains(metadataResponse.status),
              let release = try? JSONDecoder().decode(PyPIRelease.self, from: metadataResponse.data) else {
            throw DependencyError.notFound("PyPI did not describe \(distribution) \(version) in a form this reader understands.")
        }
        guard let file = chooseFile(release.urls), let url = URL(string: file.url), url.scheme == "https" else {
            throw DependencyError.unsupported("PyPI lists no wheel or source distribution of '\(distribution)' \(version) that this reader can read.")
        }
        guard let expected = file.digests?.sha256?.lowercased(), expected.count == 64 else {
            throw DependencyError.integrity("PyPI publishes no SHA-256 for \(file.filename), so it was not downloaded.")
        }

        let archive = try await transport.get(url, maxBytes: maxDownloadBytes)
        guard (200..<300).contains(archive.status) else {
            throw DependencyError.notFound("PyPI did not serve \(file.filename) (status \(archive.status)).")
        }
        let actual = SHA256.hash(data: archive.data).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else {
            throw DependencyError.integrity("\(file.filename) does not match its published SHA-256, so it was discarded.")
        }

        // Unpack into a fresh directory and move it into place, so a failure never leaves a partial release.
        let staging = directory.deletingLastPathComponent().appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var licenseText: String?
        do {
            if file.packagetype == "bdist_wheel" {
                licenseText = try unpackWheel(archive.data, into: staging)
            } else {
                try unpackSourceDistribution(archive.data, into: staging)
            }
        } catch let error as ArchiveError {
            throw DependencyError.unsupported("\(file.filename) could not be read: \(error)")
        }

        let license = licenseDescription(release.info, metadataLicense: licenseText)
        let meta = DownloadMetadata(license: license, filename: file.filename, sha256: actual)
        try JSONEncoder().encode(meta).write(to: staging.appending(path: ".complete"))
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: staging, to: directory)
        return DependencyRelease(distribution: distribution, version: version, license: license, directory: directory)
    }

    /// A pure-Python wheel when there is one, otherwise the source distribution, otherwise the smallest
    /// wheel. Platform wheels still carry the package's Python files.
    static func chooseFile(_ files: [PyPIRelease.File]) -> PyPIRelease.File? {
        func isPure(_ name: String) -> Bool { name.hasSuffix("-none-any.whl") }
        if let pure = files.first(where: { $0.packagetype == "bdist_wheel" && isPure($0.filename) }) { return pure }
        if let sdist = files.first(where: { $0.packagetype == "sdist" && $0.filename.hasSuffix(".tar.gz") }) { return sdist }
        return files.filter { $0.packagetype == "bdist_wheel" }.min { ($0.size ?? .max) < ($1.size ?? .max) }
    }

    private static func isReadablePythonFile(_ path: String) -> Bool {
        path.hasSuffix(".py") || path.hasSuffix(".pyi")
    }

    /// Writes a wheel's Python files and returns the `License` field of its METADATA, if any.
    private static func unpackWheel(_ data: Data, into directory: URL) throws -> String? {
        let archive = try ZipArchive(data: data)
        var license: String?
        for member in archive.members {
            if member.path.hasSuffix(".dist-info/METADATA"), let body = try? archive.read(member) {
                license = metadataLicense(String(decoding: body, as: UTF8.self))
                continue
            }
            // Vendored copies and test suites are not what a reader follows an import into.
            guard isReadablePythonFile(member.path), !member.path.contains(".data/") else { continue }
            try write(try archive.read(member), to: member.path, in: directory)
        }
        return license
    }

    private static func unpackSourceDistribution(_ data: Data, into directory: URL) throws {
        let entries = try TarGzArchive.extract(data) { path, _ in isReadablePythonFile(path) }
        for entry in entries {
            // The first component is the `name-version/` directory every sdist is wrapped in.
            guard let slash = entry.path.firstIndex(of: "/") else { continue }
            try write(entry.data, to: String(entry.path[entry.path.index(after: slash)...]), in: directory)
        }
    }

    private static func write(_ data: Data, to relative: String, in directory: URL) throws {
        guard let safe = ArchivePath.safe(relative) else { return }
        let target = directory.appending(path: safe)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target, options: .atomic)
    }

    private static func metadataLicense(_ metadata: String) -> String? {
        for line in metadata.split(separator: "\n", omittingEmptySubsequences: true) {
            if line.isEmpty { break }
            for key in ["License-Expression:", "License:"] where line.hasPrefix(key) {
                let value = line.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty, value != "UNKNOWN", value.count <= 80, !value.contains("\r") { return value }
            }
        }
        return nil
    }

    static func licenseDescription(_ info: PyPIRelease.Info, metadataLicense: String?) -> String {
        if let expression = info.license_expression, !expression.isEmpty { return expression }
        if let metadataLicense { return metadataLicense }
        if let classifier = info.classifiers?.first(where: { $0.hasPrefix("License ::") }) {
            return classifier.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "License declared"
        }
        if let license = info.license, !license.isEmpty, license.count <= 60, !license.contains("\n") { return license }
        return "License not declared"
    }
}

// MARK: - Trees

/// A set of source files that one lookup runs against: CPython's `Lib/`, typeshed's `stdlib/`, or the
/// unpacked files of one dependency release.
struct LibraryTree: Sendable {
    let id: String
    let displayName: String
    let packageName: String
    let version: String
    let license: String
    let kind: PythonSourceKind
    let note: String?
    let importRoots: [String]
    /// A URL for a relative path, or `nil` when the files are already on disk.
    private let remote: (@Sendable (String) -> URL?)?
    private let localBase: String

    func candidatePaths(forModule dotted: String) -> [String] {
        let path = dotted.replacingOccurrences(of: ".", with: "/")
        var result: [String] = []
        let extensions = kind == .interface ? ["pyi"] : ["py", "pyi"]
        for root in importRoots {
            let base = root.isEmpty ? path : "\(root)/\(path)"
            for ext in extensions { result.append("\(base).\(ext)") }
            for ext in extensions { result.append("\(base)/__init__.\(ext)") }
        }
        return result
    }

    func remoteURL(for relative: String) -> URL? { remote?(relative) }

    /// Dependency trees are unpacked on disk and have nothing to ask the network about.
    var hasRemote: Bool { remote != nil }

    func localURL(for relative: String, cache: URL) -> URL {
        cache.appending(path: "\(localBase)/\(relative)")
    }

    static func cpython(ref: String, version: String, note: String?) -> LibraryTree {
        LibraryTree(
            id: "cpython/\(ref)", displayName: "CPython \(version)", packageName: "CPython", version: version,
            license: PythonSourcePins.cpythonLicense, kind: .source, note: note, importRoots: ["Lib"],
            remote: { URL(string: "https://raw.githubusercontent.com/python/cpython/\(ref)/\($0)") },
            localBase: "cpython/\(ref)"
        )
    }

    static func typeshed(note: String?) -> LibraryTree {
        let commit = PythonSourcePins.typeshedCommit
        return LibraryTree(
            id: "typeshed/\(commit)", displayName: "typeshed", packageName: "typeshed", version: String(commit.prefix(7)),
            license: PythonSourcePins.typeshedLicense, kind: .interface,
            note: note, importRoots: ["stdlib"],
            remote: { URL(string: "https://raw.githubusercontent.com/python/typeshed/\(commit)/\($0)") },
            localBase: "typeshed/\(commit)"
        )
    }

    static func dependency(_ release: PythonExternalSources.DependencyRelease) -> LibraryTree {
        let base = "deps/\(release.distribution)/\(PythonExternalSources.safeComponent(release.version))"
        return LibraryTree(
            id: base, displayName: "\(release.distribution) \(release.version)", packageName: release.distribution,
            version: release.version, license: release.license, kind: .source, note: nil,
            importRoots: ["", "src"], remote: nil, localBase: base
        )
    }
}
