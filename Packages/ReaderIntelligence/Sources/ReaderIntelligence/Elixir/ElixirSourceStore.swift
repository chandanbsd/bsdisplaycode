import CryptoKit
import Foundation

/// Finds the source of names that leave an Elixir workspace.
///
/// Packages open at the version `mix.lock` fixes, from Hex, checked against the checksum in the lock file. The standard
/// library opens at the version the project states, from Hex's builds of Elixir, checked against the checksum published
/// with them. Downloads stay readable offline.
public actor ElixirSourceStore {
    private static let maxPackageBytes = 64 << 20
    private static let maxElixirBytes = 64 << 20
    private static let maxListBytes = 4 << 20
    private static let maxFiles = 5_000
    /// How many packages one lookup may download to find a module.
    private static let maxDownloads = 6

    private let archives: SourceArchiveStore
    private var trees: [String: Tree] = [:]

    public init(directory: URL, transport: any SourceTransport) {
        archives = SourceArchiveStore(directory: directory, transport: transport)
    }

    /// The indexed source of one package, or of Elixir itself.
    private struct Tree {
        let library: SavedLibrary
        let folder: URL
        let index: WorkspaceIndex
        let note: String?
    }

    // MARK: - Locating

    public func locate(
        _ external: ExternalSymbolReference, fromFile file: String, summary: ElixirProjectSummary
    ) async -> LibraryLookup {
        // A name can come from any of several modules, and their source says which has it.
        let names = external.dotted.split(separator: "|").map { ElixirSymbolName(String($0)) }
        var failure: (any Error)?
        for isGenerated in [false, true] {
            for name in names {
                do {
                    let found = isGenerated ? try await generatedLocation(of: name, fromFile: file, summary: summary)
                        : try await location(of: name, fromFile: file, summary: summary)
                    if let found { return .found(found) }
                } catch {
                    failure = failure ?? error
                }
            }
        }
        if let failure { return .unavailable(reason: (failure as? LibraryUnavailable)?.reason ?? failure.localizedDescription) }
        let modules = names.map(\.module).unique.joined(separator: "' or '")
        return .unavailable(reason: "'\(names.first?.member ?? modules)' was not found in '\(modules)'. A macro may make it.")
    }

    /// Returns `nil` when the module's source was read and does not have the name.
    private func location(
        of name: ElixirSymbolName, fromFile file: String, summary: ElixirProjectSummary
    ) async throws -> LibraryLocation? {
        let (tree, module) = try await tree(with: name.module, fromFile: file, summary: summary)
        let resolver = await tree.index.elixirResolver
        guard let member = name.member else { return location(module, in: tree) }
        let found: [SymbolDeclaration]
        if name.isType {
            found = resolver.table.declarations[member].filter { $0.kind == .typeAlias && $0.enclosingSymbol == name.module }
        } else {
            let named = resolver.functions(named: member, arity: nil, in: name.module, from: module.filePath)
            let exact = resolver.functions(named: member, arity: name.arity, in: name.module, from: module.filePath)
            found = exact.isEmpty ? named : exact
        }
        return found.first.map { location($0, in: tree) }
    }

    /// The only code in a module that defines functions by computed names with as many arguments, as `Logger` does for
    /// `info` and the other levels.
    private func generatedLocation(
        of name: ElixirSymbolName, fromFile file: String, summary: ElixirProjectSummary
    ) async throws -> LibraryLocation? {
        guard let member = name.member, let arity = name.arity, !name.isType else { return nil }
        let (tree, module) = try await tree(with: name.module, fromFile: file, summary: summary)
        guard let facts = await tree.index.file(at: module.filePath)?.elixir, let body = facts.modules.first(where: { $0.name == name.module })
        else { return nil }
        let offsets = facts.generated.filter { offset, range in
            body.start <= offset && offset < body.end && range[0] <= arity && arity <= range[1]
        }.keys
        guard offsets.count == 1, let offset = offsets.first else { return nil }
        return LibraryLocation(
            fileURL: tree.folder.appending(path: module.filePath), offset: offset, kind: .template, packageName: tree.library.name,
            version: tree.library.version, license: tree.library.license,
            note: [tree.note, "This code defines '\(member)' and functions like it."].compactMap { $0 }.joined(separator: " ")
        )
    }

    private func location(_ declaration: SymbolDeclaration, in tree: Tree) -> LibraryLocation {
        LibraryLocation(
            fileURL: tree.folder.appending(path: declaration.filePath), offset: declaration.range.offset, kind: .source,
            packageName: tree.library.name, version: tree.library.version, license: tree.library.license, note: tree.note
        )
    }

    /// The library that has a module, and the module in it.
    private func tree(
        with module: String, fromFile file: String, summary: ElixirProjectSummary
    ) async throws -> (Tree, SymbolDeclaration) {
        func find(in tree: Tree) async -> SymbolDeclaration? {
            await tree.index.elixirResolver.modules(named: module, from: "").first
        }
        if ElixirModules.areStandard(module) {
            let tree = try await standardLibrary(for: summary.toolchain(forFile: file))
            if let declaration = await find(in: tree) { return (tree, declaration) }
        }
        let releases = try releases(forFile: file, summary: summary)
        var downloads = 0
        for release in ElixirModules.order(releases, for: module) {
            // A package that is here already costs nothing to look into, however unlikely it is.
            let isSaved = await archives.isSaved(Self.path(of: release.package))
            guard isSaved || (release.isLikely && downloads < Self.maxDownloads) else { continue }
            if !isSaved { downloads += 1 }
            let tree = try await tree(of: release.package)
            if let declaration = await find(in: tree) { return (tree, declaration) }
        }
        let app = summary.lockFile(forFile: file)?.gitApps.first { ElixirModules.isLikely($0, for: module) }
        if let app {
            throw LibraryUnavailable(reason: "'\(module)' seems to come from '\(app)', which mix.lock takes from Git. This reader downloads packages from Hex only.")
        }
        throw LibraryUnavailable(reason: releases.isEmpty
            ? "'\(module)' is not in this workspace, and there is no mix.lock to say which package has it."
            : "No package in mix.lock seems to have '\(module)'. A macro may make it, or it is made when the project is built.")
    }

    /// The published packages that code in a file can use.
    private func releases(forFile file: String, summary: ElixirProjectSummary) throws -> [MixLockedPackage] {
        if let lock = summary.lockFile(forFile: file) { return lock.packages }
        return (summary.project(forFile: file)?.dependencies ?? []).compactMap { dependency in
            guard dependency.source == .hex, let version = dependency.exactVersion else { return nil }
            return MixLockedPackage(
                app: dependency.name, package: dependency.package, version: version, innerChecksum: nil, outerChecksum: nil, repository: "hexpm"
            )
        }
    }

    // MARK: - Packages

    private static func path(of package: MixLockedPackage) -> String { "packages/\(package.package)/\(package.version)" }

    private func tree(of package: MixLockedPackage) async throws -> Tree {
        guard package.repository == "hexpm" else {
            throw LibraryUnavailable(
                reason: "'\(package.package)' comes from the private repository '\(package.repository)', which this reader cannot open."
            )
        }
        let path = Self.path(of: package)
        let library = try await archives.library(at: path) { try await Self.download(package, with: $0) }
        return try await tree(at: path, library: library, note: nil)
    }

    private static func download(
        _ package: MixLockedPackage, with downloader: SourceDownloader
    ) async throws -> (SavedLibrary, [ArchiveEntry]) {
        let name = "\(package.package) \(package.version)"
        let archive = try await downloader.data(
            from: "https://repo.hex.pm/tarballs/\(package.package)-\(package.version).tar", maxBytes: maxPackageBytes, name: name
        )
        do {
            let parts = try TarGzArchive.extract(tar: archive) { path, _ in ["VERSION", "metadata.config", "contents.tar.gz"].contains(path) }
            func part(_ name: String) -> Data { parts.first { $0.path == name }?.data ?? Data() }
            if let checksum = package.outerChecksum {
                try downloader.check(archive, sha256: checksum, name: name)
            } else if let checksum = package.innerChecksum {
                // Old lock files have only the checksum of what is in the archive.
                try downloader.check(part("VERSION") + part("metadata.config") + part("contents.tar.gz"), sha256: checksum, name: name)
            } else {
                try downloader.check(archive, sha256: try await publishedChecksum(of: package, with: downloader), name: name)
            }
            let files = try TarGzArchive.extract(part("contents.tar.gz")) { path, _ in path.hasPrefix("lib/") && path.hasSuffix(".ex") }
            let license = licenses(in: String(decoding: part("metadata.config"), as: UTF8.self))
            return (SavedLibrary(name: package.package, version: package.version, license: license ?? "see the package's license file"), files)
        } catch let error as ArchiveError {
            throw LibraryUnavailable(reason: "\(name) could not be read: \(error.localizedDescription)")
        }
    }

    /// The checksum that Hex states for a version that no lock file lists.
    private static func publishedChecksum(of package: MixLockedPackage, with downloader: SourceDownloader) async throws -> String {
        struct Release: Decodable { let checksum: String }
        let name = "\(package.package) \(package.version)"
        let data = try await downloader.data(
            from: "https://hex.pm/api/packages/\(package.package)/releases/\(package.version)", maxBytes: maxListBytes, name: name
        )
        guard let release = try? JSONDecoder().decode(Release.self, from: data) else {
            throw LibraryUnavailable(reason: "Hex states no checksum for \(name), so it was not downloaded.")
        }
        return release.checksum
    }

    /// `{<<"licenses">>,[<<"MIT">>]}.` in the package's metadata.
    static func licenses(in metadata: String) -> String? {
        guard let list = TextPattern(#"<<"licenses">>\s*,\s*\[([^\]]*)\]"#).firstCapture(in: metadata) else { return nil }
        let names = TextPattern(#"<<"([^"]+)"(?:/utf8)?>>"#).captures(in: list)
        return names.isEmpty ? nil : names.joined(separator: " AND ")
    }

    // MARK: - Standard library

    private func standardLibrary(for toolchain: ElixirToolchain.Selection) async throws -> Tree {
        switch toolchain {
        case .unavailable(let reason):
            throw LibraryUnavailable(reason: reason)
        case .release(let version, let note):
            let path = "elixir/\(version)"
            let library = try await archives.library(at: path) { try await Self.downloadElixir(version, with: $0) }
            return try await tree(at: path, library: library, note: note)
        }
    }

    private static func downloadElixir(
        _ version: String, with downloader: SourceDownloader
    ) async throws -> (SavedLibrary, [ArchiveEntry]) {
        let name = "Elixir \(version)"
        let root = "https://builds.hex.pm/builds/elixir"
        let list = try await downloader.data(from: "\(root)/builds.txt", maxBytes: maxListBytes, name: name)
        // `v1.17.3 <commit> <date> <sha256>`
        let line = String(decoding: list, as: UTF8.self).split(separator: "\n").map { $0.split(separator: " ") }.first { $0.first == "v\(version)" }
        guard let line, line.count >= 4 else {
            throw LibraryUnavailable(reason: "Hex publishes no build of Elixir \(version) with a checksum.")
        }
        let archive = try await downloader.data(from: "\(root)/v\(version).zip", maxBytes: maxElixirBytes, name: name)
        try downloader.check(archive, sha256: String(line[3]), name: name)
        do {
            let zip = try ZipArchive(data: archive)
            let files = try zip.members.filter { $0.path.hasPrefix("lib/") && $0.path.hasSuffix(".ex") }.map {
                ArchiveEntry(path: $0.path, data: try zip.read($0))
            }
            return (SavedLibrary(name: "Elixir", version: version, license: "Apache-2.0"), files)
        } catch let error as ArchiveError {
            throw LibraryUnavailable(reason: "\(name) could not be read: \(error.localizedDescription)")
        }
    }

    // MARK: - Indexing

    /// Indexes a saved library the first time it is asked for. The bodies of functions are left out.
    private func tree(at path: String, library: SavedLibrary, note: String?) async throws -> Tree {
        if let tree = trees[path] { return Tree(library: tree.library, folder: tree.folder, index: tree.index, note: note) }
        let folder = archives.folder(path)
        let files = await Task.detached(priority: .userInitiated) {
            let paths = (FileManager.default.subpaths(atPath: folder.path) ?? []).filter { $0.hasSuffix(".ex") }.sorted()
            return paths.prefix(Self.maxFiles).compactMap { path in
                (try? String(contentsOf: folder.appending(path: path), encoding: .utf8)).map {
                    ElixirIndexer.index(source: $0, path: path, contentHash: "", readsBodies: false)
                }
            }
        }.value
        let index = WorkspaceIndex(capacity: Self.maxFiles)
        for file in files { await index.insert(file) }
        let tree = Tree(library: library, folder: folder, index: index, note: note)
        trees[path] = tree
        return tree
    }

    // MARK: - Downloading ahead

    /// Downloads the standard library and every package that the projects depend on themselves. Returns the failures by
    /// package.
    public func downloadDependencies(of summary: ElixirProjectSummary) async -> [String: String] {
        var failures: [String: String] = [:]
        for project in summary.projects {
            let toolchain = summary.toolchain(forFile: project.id)
            if case .release = toolchain {
                do { _ = try await standardLibrary(for: toolchain) } catch { failures["Elixir"] = error.localizedDescription }
            }
            let releases = (try? releases(forFile: project.id, summary: summary)) ?? []
            for dependency in project.dependencies where dependency.source == .hex {
                guard let release = releases.first(where: { $0.app == dependency.name }) else { continue }
                do { _ = try await tree(of: release) } catch { failures[release.package] = error.localizedDescription }
            }
        }
        return failures
    }
}

/// Which library has a module. Nothing states it, but packages name their modules after themselves.
enum ElixirModules {
    /// The first names of the modules in Elixir's own applications.
    private static let standard: Set<String> = [
        "Access", "Agent", "Application", "Atom", "Base", "Behaviour", "Bitwise", "Calendar", "Code", "Collectable", "Config", "Date", "DateTime",
        "Dict", "Duration", "DynamicSupervisor", "EEx", "Enum", "Enumerable", "ExUnit", "Exception", "File", "Float", "Function", "GenEvent",
        "GenServer", "HashDict", "HashSet", "IEx", "IO", "Inspect", "Integer", "JSON", "Kernel", "Keyword", "List", "Logger", "Macro", "Map",
        "MapSet", "Mix", "Module", "NaiveDateTime", "Node", "OptionParser", "PartitionSupervisor", "Path", "Port", "Process", "Protocol",
        "Range", "Record", "Regex", "Registry", "Set", "Stream", "String", "StringIO", "Supervisor", "System", "Task", "Time", "Tuple", "URI",
        "Version",
    ]

    /// Packages whose modules have the first name of another package.
    private static let packages: [(prefix: String, package: String)] = [
        ("Ecto.Adapter", "ecto_sql"), ("Ecto.Migrat", "ecto_sql"), ("Phoenix.Component", "phoenix_live_view"),
        ("Phoenix.Live", "phoenix_live_view"), ("Phoenix.Template", "phoenix_template"), ("Phoenix.View", "phoenix_view"),
        ("Plug.Cowboy", "plug_cowboy"), ("Plug.Crypto", "plug_crypto"),
    ]

    struct Candidate {
        let package: MixLockedPackage
        /// Whether its name has anything to do with the module's.
        let isLikely: Bool
    }

    static func areStandard(_ module: String) -> Bool {
        let first = String(module.prefix { $0 != "." })
        // `ArgumentError` and the other exceptions have one name.
        return standard.contains(first) || (first == module && first.hasSuffix("Error"))
    }

    /// `phoenixliveview` for `Phoenix.LiveView` and `phoenix_live_view`.
    private static func plain(_ name: String) -> String { name.lowercased().filter { $0 != "_" && $0 != "." } }

    static func isLikely(_ package: String, for module: String) -> Bool {
        let first = plain(String(module.prefix { $0 != "." }))
        return plain(module).hasPrefix(plain(package)) || plain(package).hasPrefix(first)
    }

    /// Packages in the order in which they probably have a module: the one with the longest name that the module's starts
    /// with, those with the same first name, and the others.
    static func order(_ packages: [MixLockedPackage], for module: String) -> [Candidate] {
        let known = self.packages.first { module.hasPrefix($0.prefix) }?.package
        func rank(_ package: MixLockedPackage) -> Int {
            // An application can have another name than its package.
            let names = [package.package, package.app]
            if let known, names.contains(known) { return 10_000 }
            if let name = names.map(plain).filter(plain(module).hasPrefix).max(by: { $0.count < $1.count }) { return 100 + name.count }
            return names.contains { isLikely($0, for: module) } ? 50 : 0
        }
        var ranked: [(package: MixLockedPackage, rank: Int)] = packages.map { ($0, rank($0)) }
        ranked.sort { first, second in
            first.rank == second.rank ? first.package.package < second.package.package : first.rank > second.rank
        }
        return ranked.map { Candidate(package: $0.package, isLikely: $0.rank > 0) }
    }
}
