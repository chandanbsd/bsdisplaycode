import CryptoKit
import Foundation

/// Finds the source of names that leave a Go workspace.
///
/// Modules open at the version `go.mod` fixes, from Go's module proxy, checked against `go.sum` or Go's public
/// checksum database. The standard library opens at the version the project states, checked against the checksum that
/// Go publishes with it. Downloads stay readable offline.
public actor GoSourceStore {
    private static let maxModuleBytes = 128 << 20
    private static let maxStandardLibraryBytes = 96 << 20
    private static let maxChecksumBytes = 1 << 20
    /// Every file of a module counts toward its checksum, so none can be left out for its size.
    private static let limits = ArchiveLimits(maxEntrySize: 128 << 20, maxTotalSize: 512 << 20, maxEntries: 60_000)
    /// How many times one lookup follows a name into another package.
    private static let maxHops = 12

    private let archives: SourceArchiveStore
    private var packages: [String: Package] = [:]

    public init(directory: URL, transport: any SourceTransport) {
        archives = SourceArchiveStore(directory: directory, transport: transport)
    }

    /// The indexed files of one package of a saved module.
    private struct Package {
        let library: SavedLibrary
        let folder: URL
        /// The package's folder in the module.
        let directory: String
        let index: WorkspaceIndex
        let note: String?
    }

    // MARK: - Locating

    public func locate(
        _ external: ExternalSymbolReference, fromFile file: String, summary: GoProjectSummary
    ) async -> LibraryLookup {
        do {
            return .found(try await locate(external.dotted, fromFile: file, summary: summary))
        } catch {
            return .unavailable(reason: (error as? LibraryUnavailable)?.reason ?? error.localizedDescription)
        }
    }

    private func locate(_ name: String, fromFile file: String, summary: GoProjectSummary) async throws -> LibraryLocation {
        var name = name
        for _ in 0..<Self.maxHops {
            let (path, member) = Self.split(name)
            let package = try await self.package(path, fromFile: file, summary: summary)
            let resolver = await package.index.goResolver
            guard let member else {
                guard let target = resolver.packageTarget(inDirectory: package.directory) else { break }
                return location(target, in: package)
            }
            let entities = resolver.entities(inLibrary: member, directory: package.directory)
            let targets = entities.compactMap(resolver.target)
            if let target = targets.first {
                return location(target, in: package, others: targets.count - 1)
            }
            // Its type, or something it embeds, is declared in another package.
            guard case .external(let next)? = entities.first, next != name else {
                throw LibraryUnavailable(reason: "'\(member)' was not found in '\(path)' \(package.library.version).")
            }
            name = next
        }
        throw LibraryUnavailable(reason: "'\(name)' could not be followed to its declaration.")
    }

    /// `net/http` and `Server.Close` for `net/http.Server.Close`. The dot in `gopkg.in/yaml.v3` is part of the path,
    /// and what a package exports starts with a capital.
    static func split(_ name: String) -> (path: String, member: String?) {
        if name.hasPrefix("builtin.") { return ("builtin", String(name.dropFirst("builtin.".count))) }
        if name.hasPrefix("C.") { return ("C", String(name.dropFirst(2))) }
        let start = name.lastIndex(of: "/") ?? name.startIndex
        var dot = name[start...].firstIndex(of: ".")
        while let index = dot {
            let next = name.index(after: index)
            if next < name.endIndex, name[next].isUppercase { return (String(name[..<index]), String(name[next...])) }
            dot = name[next...].firstIndex(of: ".")
        }
        return (name, nil)
    }

    private func location(_ target: NavigationTarget, in package: Package, others: Int = 0) -> LibraryLocation {
        let notes = [
            package.note, others > 0 ? "\(others + 1) definitions match (build constraints); this is the first." : nil,
        ].compactMap { $0 }
        return LibraryLocation(
            fileURL: package.folder.appending(path: target.filePath), offset: target.offset, kind: .source,
            packageName: package.library.name, version: package.library.version, license: package.library.license,
            note: notes.isEmpty ? nil : notes.joined(separator: " ")
        )
    }

    // MARK: - Packages

    private func package(_ path: String, fromFile file: String, summary: GoProjectSummary) async throws -> Package {
        if path == "C" {
            throw LibraryUnavailable(reason: "This name comes from C code through cgo, which has no Go source.")
        }
        // Only the paths of the standard library start without a domain.
        if path.split(separator: "/").first?.contains(".") != true {
            return try await standardPackage(path, fromFile: file, summary: summary)
        }
        let releases = summary.releases(providing: path, forFile: file)
        guard !releases.isEmpty else {
            throw LibraryUnavailable(
                reason: "No module that go.mod requires provides '\(path)', so there is no source to open."
            )
        }
        for release in releases {
            if let folder = release.replacedBy {
                throw LibraryUnavailable(
                    reason: "go.mod replaces '\(release.path)' with the folder '\(folder)', which has no such package in this workspace."
                )
            }
            let folder = "modules/\(Self.escaped(release.path))/\(release.version)"
            let library = try await archives.library(at: folder) { try await Self.download(release, with: $0) }
            let directory = String(path.dropFirst(release.importPath.count).drop { $0 == "/" })
            // A longer module path can stop short of a package that another module has.
            if let package = await package(in: folder, directory: directory, library: library, note: nil) { return package }
        }
        throw LibraryUnavailable(reason: "'\(path)' has no Go source in \(releases[0].path) \(releases[0].version).")
    }

    private func standardPackage(_ path: String, fromFile file: String, summary: GoProjectSummary) async throws -> Package {
        switch summary.toolchain(forFile: file) {
        case .unavailable(let reason):
            throw LibraryUnavailable(reason: reason)
        case .release(let version, let note):
            let folder = "std/go\(version)"
            let library = try await archives.library(at: folder) { try await Self.downloadStandardLibrary(version, with: $0) }
            // Packages that the standard library is built with are in a folder of their own.
            for directory in [path, "vendor/\(path)"] {
                if let package = await package(in: folder, directory: directory, library: library, note: note) { return package }
            }
            throw LibraryUnavailable(reason: "The Go \(version) standard library has no package '\(path)'.")
        }
    }

    /// Indexes the files of one folder the first time it is asked for. Function bodies are left out.
    private func package(in path: String, directory: String, library: SavedLibrary, note: String?) async -> Package? {
        // An import path is text in the opened project, and must not lead out of the library.
        guard directory.isEmpty || ArchivePath.safe(directory) == directory else { return nil }
        let key = "\(path)/\(directory)"
        if let package = packages[key] {
            return Package(library: library, folder: package.folder, directory: directory, index: package.index, note: note)
        }
        let folder = archives.folder(path)
        let files = await Task.detached(priority: .userInitiated) {
            let source = directory.isEmpty ? folder : folder.appending(path: directory)
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: source.path)) ?? []).filter { $0.hasSuffix(".go") }
            return names.sorted().compactMap { name -> FileIndexSnapshot? in
                guard let text = try? String(contentsOf: source.appending(path: name), encoding: .utf8) else { return nil }
                return GoIndexer.index(
                    source: text, path: WorkspacePath.joining(directory, name), contentHash: "", readsBodies: false
                )
            }
        }.value
        guard !files.isEmpty else { return nil }
        let index = WorkspaceIndex()
        for file in files { await index.insert(file) }
        let package = Package(library: library, folder: folder, directory: directory, index: index, note: note)
        packages[key] = package
        return package
    }

    // MARK: - Downloading

    /// A capital letter is written as `!` and the small letter, since some file systems do not tell them apart.
    static func escaped(_ path: String) -> String {
        path.map { $0.isUppercase ? "!\($0.lowercased())" : String($0) }.joined()
    }

    private static func isKept(_ path: String) -> Bool {
        path.hasSuffix(".go") && !path.hasSuffix("_test.go") && !path.split(separator: "/").contains("testdata")
    }

    private static func download(
        _ release: GoRelease, with downloader: SourceDownloader
    ) async throws -> (SavedLibrary, [ArchiveEntry]) {
        let name = "\(release.path) \(release.version)"
        let checksum = if let stated = release.checksum { stated } else {
            try await publishedChecksum(of: release, with: downloader)
        }
        let data = try await downloader.data(
            from: "https://proxy.golang.org/\(escaped(release.path))/@v/\(escaped(release.version)).zip", maxBytes: maxModuleBytes,
            name: name
        )
        let prefix = "\(release.path)@\(release.version)/"
        var files: [ArchiveEntry] = []
        var license: String?
        do {
            let archive = try ZipArchive(data: data, limits: limits)
            var lines: [(path: String, line: String)] = []
            for member in archive.members {
                let content = try archive.read(member)
                lines.append((member.path, "\(ContentHash.hex(of: content))  \(member.path)\n"))
                guard member.path.hasPrefix(prefix) else { continue }
                let relative = String(member.path.dropFirst(prefix.count))
                if isKept(relative) { files.append(ArchiveEntry(path: relative, data: content)) }
                if license == nil, relative.uppercased().hasPrefix("LICENSE") || relative.uppercased().hasPrefix("COPYING") {
                    license = LicenseText.identifier(of: String(decoding: content, as: UTF8.self))
                }
            }
            // Go's `h1` checksum is that of a list of every file with its own checksum.
            let list = lines.sorted { $0.path.utf8.lexicographicallyPrecedes($1.path.utf8) }.map(\.line).joined()
            let sum = "h1:" + Data(SHA256.hash(data: Data(list.utf8))).base64EncodedString()
            guard sum == checksum else {
                throw LibraryUnavailable(reason: "\(name) does not match its checksum in go.sum, so it was discarded.")
            }
        } catch let error as ArchiveError {
            throw LibraryUnavailable(reason: "\(name) could not be read: \(error.localizedDescription)")
        }
        return (SavedLibrary(name: release.path, version: release.version, license: license ?? "see the module's license file"), files)
    }

    /// The checksum that Go's public database has for a module that no `go.sum` lists.
    private static func publishedChecksum(of release: GoRelease, with downloader: SourceDownloader) async throws -> String {
        let name = "\(release.path) \(release.version)"
        let record = try await downloader.data(
            from: "https://sum.golang.org/lookup/\(escaped(release.path))@\(escaped(release.version))", maxBytes: maxChecksumBytes,
            name: "The checksum of \(name)"
        )
        guard let sum = GoModuleParser.checksums(String(decoding: record, as: UTF8.self))[name] else {
            throw LibraryUnavailable(reason: "Go's checksum database has no checksum for \(name), so it was not downloaded.")
        }
        return sum
    }

    private static func downloadStandardLibrary(
        _ version: String, with downloader: SourceDownloader
    ) async throws -> (SavedLibrary, [ArchiveEntry]) {
        let name = "The Go \(version) standard library"
        let address = "https://dl.google.com/go/go\(version).src.tar.gz"
        let checksum = try await downloader.data(from: "\(address).sha256", maxBytes: maxChecksumBytes, name: name)
        let archive = try await downloader.data(from: address, maxBytes: maxStandardLibraryBytes, name: name)
        try downloader.check(
            archive, sha256: String(decoding: checksum, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), name: name
        )
        let prefix = "go/src/"
        do {
            let entries = try TarGzArchive.extract(archive) { path, _ in
                path.hasPrefix(prefix) && isKept(path) && !path.hasPrefix("go/src/cmd/")
            }
            let files = entries.map { ArchiveEntry(path: String($0.path.dropFirst(prefix.count)), data: $0.data) }
            return (SavedLibrary(name: "Go standard library", version: version, license: "BSD-3-Clause"), files)
        } catch let error as ArchiveError {
            throw LibraryUnavailable(reason: "\(name) could not be read: \(error.localizedDescription)")
        }
    }

    // MARK: - Downloading ahead

    /// Downloads the standard library and every module that the projects require themselves. Returns the failures by
    /// module.
    public func downloadDependencies(of summary: GoProjectSummary) async -> [String: String] {
        var failures: [String: String] = [:]
        for module in summary.modules {
            if case .release = summary.toolchain(forFile: module.id) {
                do { _ = try await package("builtin", fromFile: module.id, summary: summary) } catch {
                    failures["std"] = error.localizedDescription
                }
            }
            for requirement in module.directRequirements {
                guard let release = summary.releases(providing: requirement.path, forFile: module.id).first, release.replacedBy == nil
                else { continue }
                do {
                    let folder = "modules/\(Self.escaped(release.path))/\(release.version)"
                    _ = try await archives.library(at: folder) { try await Self.download(release, with: $0) }
                } catch {
                    failures[release.path] = error.localizedDescription
                }
            }
        }
        return failures
    }
}
