import Foundation

/// Finds the source of names that leave a Rust workspace.
///
/// Dependencies open at the version `Cargo.lock` fixes, from crates.io, checked against the lock file's SHA-256. The
/// standard library opens at the version the project states, from Rust's own servers, checked against the release
/// manifest. Downloads stay readable offline.
public actor RustSourceStore {
    private static let maxCrateBytes = 64 << 20
    private static let maxStandardLibraryBytes = 96 << 20
    private static let maxManifestBytes = 8 << 20
    private static let maxFiles = 20_000
    /// How many times one lookup follows a re-export into another crate.
    private static let maxHops = 6
    /// Crates of the standard library worth reading. The rest are what it is built from.
    private static let standardCrates = ["alloc", "core", "proc_macro", "std", "test"]

    private let archives: SourceArchiveStore
    private var trees: [String: Tree] = [:]

    public init(directory: URL, transport: any SourceTransport) {
        archives = SourceArchiveStore(directory: directory, transport: transport)
    }

    /// The indexed source of one crate, or of the standard library.
    private struct Tree {
        let library: SavedLibrary
        let folder: URL
        let index: WorkspaceIndex
        let packages: [CargoPackage]
    }

    /// From where a crate is named: a package, with what fixes its dependencies.
    private struct Origin {
        let package: CargoPackage?
        /// The crate itself in the lock file, whose entry lists the versions it uses.
        let locked: CargoLockedCrate?
        let lock: CargoLockFile?
        let toolchain: RustToolchain.Selection
    }

    // MARK: - Locating

    public func locate(
        _ external: ExternalSymbolReference, fromFile file: String, summary: RustProjectSummary
    ) async -> LibraryLookup {
        do {
            return .found(try await locate(external.dotted, from: origin(ofFile: file, in: summary), hops: 0))
        } catch {
            return .unavailable(reason: (error as? LibraryUnavailable)?.reason ?? error.localizedDescription)
        }
    }

    private func origin(ofFile file: String, in summary: RustProjectSummary) -> Origin {
        let package = summary.package(forFile: file)
        let lock = summary.lockFile(forFile: file)
        return Origin(
            package: package, locked: lock?.crates.first { $0.source == .local && $0.name == package?.name }, lock: lock,
            toolchain: RustToolchain.select(channel: summary.toolchain(forFile: file), oldest: package?.rustVersion)
        )
    }

    /// - Parameter name: A path such as `serde::Serialize`, or a member of what something gives, such as
    ///   `std::env::args().next`.
    private func locate(_ name: String, from origin: Origin, hops: Int) async throws -> LibraryLocation {
        guard let expression = RustExpression(name), hops <= Self.maxHops else {
            throw LibraryUnavailable(reason: "'\(name)' could not be followed to its declaration.")
        }
        let path: [String] = switch expression.base {
        case .path(let path), .call(let path): path
        case .literal, .value: []
        }
        guard let crate = path.first else { throw LibraryUnavailable(reason: "There is no name to look up.") }
        let isStandard = RustModuleGraph.standardCrates.contains(crate)
        let (tree, next) = isStandard
            ? (try await standardLibrary(for: origin), origin) : try await self.crate(crate, from: origin)

        let resolver = await tree.index.rustResolver
        let entities = resolver.entities(inLibrary: expression, crate: isStandard ? crate : nil)
        let targets = entities.compactMap(resolver.target)
        // Why this release was chosen is only a question for the standard library.
        let note: String? = if isStandard, case .release(_, let note) = origin.toolchain { note } else { nil }
        if let target = targets.first {
            if case .generated = entities.first {
                return location(
                    target.filePath, target.offset, in: tree, kind: .template,
                    notes: [note, "This macro call generates '\(target.title)'."]
                )
            }
            let others = targets.count > 1
                ? "\(targets.count) definitions match (platform or feature branches); this is the first." : nil
            return location(target.filePath, target.offset, in: tree, notes: [note, others])
        }
        // A crate can offer what another declares, as `serde` does with `serde_core`.
        var failure: (any Error)?
        for case .external(let other) in entities where other != name {
            do {
                return try await locate(other, from: next, hops: hops + 1)
            } catch {
                failure = failure ?? error
            }
        }
        if let failure { throw failure }
        if isStandard, expression.steps.isEmpty, let template = numericTemplate(for: path, in: tree, note: note) { return template }
        throw LibraryUnavailable(
            reason: "'\(name)' was not found in \(tree.library.name) \(tree.library.version). A macro may generate it."
        )
    }

    private func location(
        _ path: String, _ offset: Int, in tree: Tree, kind: LibraryLocation.Kind = .source, notes: [String?]
    ) -> LibraryLocation {
        LibraryLocation(
            fileURL: tree.folder.appending(path: path), offset: offset, kind: kind, packageName: tree.library.name,
            version: tree.library.version, license: tree.library.license,
            note: notes.compactMap { $0 }.isEmpty ? nil : notes.compactMap { $0 }.joined(separator: " ")
        )
    }

    /// The methods of `u32` and its like are written once, in a macro for all of them.
    private func numericTemplate(for path: [String], in tree: Tree, note: String?) -> LibraryLocation? {
        guard path.count == 4, path[1] == "primitive", let kind = path[2].first, "ui".contains(kind) else { return nil }
        let file = "core/src/num/\(kind == "u" ? "uint" : "int")_macros.rs"
        guard let text = try? String(contentsOf: tree.folder.appending(path: file), encoding: .utf8),
              let range = TextPattern("(?<=fn )\(NSRegularExpression.escapedPattern(for: path[3]))\\b").firstRange(in: text)
        else { return nil }
        return location(
            file, range.location, in: tree, kind: .template,
            notes: [note, "This macro declares the method for every integer type."]
        )
    }

    // MARK: - Crates

    private func crate(_ name: String, from origin: Origin) async throws -> (Tree, Origin) {
        let locked = try await release(of: name, from: origin)
        let path = "crates/\(locked.name)/\(locked.version)"
        let library = try await archives.library(at: path) { try await Self.download(locked, with: $0) }
        let tree = try await tree(at: path, library: library)
        let next = Origin(package: tree.packages.first, locked: locked, lock: origin.lock, toolchain: origin.toolchain)
        return (tree, next)
    }

    /// The published version of a crate that the project uses. A range alone fixes nothing.
    private func release(of name: String, from origin: Origin) async throws -> CargoLockedCrate {
        guard let dependency = origin.package?.dependencies.first(where: { CargoPackage.crateName(of: $0.package) == name || $0.name == name })
        else {
            throw LibraryUnavailable(
                reason: "'\(name)' is not in this workspace, the standard library or a dependency that Cargo.toml declares, so there is no source to open."
            )
        }
        let package = dependency.package
        // Only the project knows this crate. One with its name on crates.io is someone else's, and asking for it would
        // tell the name to others.
        let isLocal = LibraryUnavailable(
            reason: "'\(package)' is in a folder outside this workspace. Open the folder that holds both to read it here."
        )
        guard dependency.directory == nil else { throw isLocal }
        func elsewhere(_ source: String) -> LibraryUnavailable {
            LibraryUnavailable(reason: "'\(package)' comes from \(source). This reader downloads crates from crates.io only.")
        }
        if let source = dependency.otherSource { throw elsewhere(source) }
        if let lock = origin.lock {
            let versions = lock.crates.filter { $0.name == package }
            // Of several versions, the entry of the crate that uses it names the right one.
            let stated = origin.locked?.dependencies.map { $0.split(separator: " ").map(String.init) }
                .first { $0.first == package && $0.count > 1 }.map { $0[1] }
            // Two registries can have the same version, and then the version names neither.
            let candidates = versions.count == 1 ? versions : versions.filter { $0.version == stated }
            guard candidates.count == 1, let chosen = candidates.first else {
                throw LibraryUnavailable(reason: versions.isEmpty
                    ? "'\(package)' is not in \(lock.path), so its version is not known. Update the lock file to read it here."
                    : "\(lock.path) has several versions of '\(package)' and does not say which one this code uses.")
            }
            switch chosen.source {
            case .cratesIO: return chosen
            case .local: throw isLocal
            case .other(let source): throw elsewhere(source)
            }
        }
        guard let version = dependency.exactVersion else {
            throw LibraryUnavailable(
                reason: "'\(package)' is declared but not fixed to one version, so no source is opened. Add a Cargo.lock to read it here."
            )
        }
        return CargoLockedCrate(name: package, version: version, source: .cratesIO, checksum: nil, dependencies: [])
    }

    private static func download(
        _ crate: CargoLockedCrate, with downloader: SourceDownloader
    ) async throws -> (SavedLibrary, [ArchiveEntry]) {
        let name = "\(crate.name) \(crate.version)"
        let checksum = if let stated = crate.checksum { stated } else {
            try await publishedChecksum(of: crate, with: downloader)
        }
        let archive = try await downloader.data(
            from: "https://static.crates.io/crates/\(crate.name)/\(crate.name)-\(crate.version).crate",
            maxBytes: maxCrateBytes, name: name
        )
        try downloader.check(archive, sha256: checksum, name: name)
        let root = "\(crate.name)-\(crate.version)/"
        let files = try unpack(archive, name: name) { path in
            guard path.hasPrefix(root) else { return nil }
            let relative = String(path.dropFirst(root.count))
            return relative == "Cargo.toml" || relative.hasSuffix(".rs") ? relative : nil
        }
        let manifest = files.first { $0.path == "Cargo.toml" }.map { String(decoding: $0.data, as: UTF8.self) } ?? ""
        let license = CargoParser.packages(in: ["Cargo.toml": manifest]).first?.license
        return (SavedLibrary(name: crate.name, version: crate.version, license: license ?? "see the crate's license file"), files)
    }

    /// The checksum in the crates.io index, for a version that no lock file lists.
    private static func publishedChecksum(of crate: CargoLockedCrate, with downloader: SourceDownloader) async throws -> String {
        struct Entry: Decodable {
            let vers: String
            let cksum: String
        }
        let name = crate.name.lowercased()
        let folder = switch name.count {
        case 1, 2: "\(name.count)"
        case 3: "3/\(name.prefix(1))"
        default: "\(name.prefix(2))/\(name.dropFirst(2).prefix(2))"
        }
        let index = try await downloader.data(
            from: "https://index.crates.io/\(folder)/\(name)", maxBytes: maxManifestBytes, name: crate.name
        )
        let entries = String(decoding: index, as: UTF8.self).split(separator: "\n")
            .compactMap { try? JSONDecoder().decode(Entry.self, from: Data($0.utf8)) }
        guard let entry = entries.first(where: { $0.vers == crate.version }) else {
            throw LibraryUnavailable(reason: "crates.io has no version \(crate.version) of '\(crate.name)'.")
        }
        return entry.cksum
    }

    // MARK: - Standard library

    private func standardLibrary(for origin: Origin) async throws -> Tree {
        guard case .release(let release, _) = origin.toolchain else {
            if case .unavailable(let reason) = origin.toolchain { throw LibraryUnavailable(reason: reason) }
            throw LibraryUnavailable(reason: RustToolchain.unstated)
        }
        let path = "toolchains/\(release.name)"
        let library = try await archives.library(at: path) { downloader in
            let title = "The Rust \(release.name) standard library"
            let manifest = try await downloader.data(from: release.manifest, maxBytes: Self.maxManifestBytes, name: title)
            guard let source = RustToolchain.source(in: String(decoding: manifest, as: UTF8.self)) else {
                throw LibraryUnavailable(reason: "\(title) is not in its release's list of files.")
            }
            let name = "The Rust \(source.version) standard library"
            let archive = try await downloader.data(from: source.url, maxBytes: Self.maxStandardLibraryBytes, name: name)
            try downloader.check(archive, sha256: source.sha256, name: name)
            let files = try Self.unpack(archive, name: name, relative: Self.standardLibraryPath)
            return (SavedLibrary(name: "Rust standard library", version: source.version, license: "MIT OR Apache-2.0"), files)
        }
        return try await tree(at: path, library: library)
    }

    /// `core/src/option.rs` for `rust-src-1.75.0/rust-src/lib/rustlib/src/rust/library/core/src/option.rs`.
    private static func standardLibraryPath(_ path: String) -> String? {
        guard let library = path.range(of: "/library/") else { return nil }
        let relative = path[library.upperBound...]
        let parts = relative.split(separator: "/")
        guard parts.count >= 2, standardCrates.contains(String(parts[0])) else { return nil }
        let isSource = parts[1] == "src" && relative.hasSuffix(".rs") && !parts.contains("tests")
        return isSource || (parts.count == 2 && parts[1] == "Cargo.toml") ? String(relative) : nil
    }

    // MARK: - Unpacking and indexing

    /// - Parameter relative: Where to keep a file of the archive, or `nil` to leave it out.
    private static func unpack(_ archive: Data, name: String, relative: (String) -> String?) throws -> [ArchiveEntry] {
        do {
            let entries = try TarGzArchive.extract(archive, include: { path, _ in relative(path) != nil })
            return entries.compactMap { entry in relative(entry.path).map { ArchiveEntry(path: $0, data: entry.data) } }
        } catch let error as ArchiveError {
            throw LibraryUnavailable(reason: "\(name) could not be read: \(error.localizedDescription)")
        }
    }

    /// Indexes a saved library the first time it is asked for. Only what others can name is read, so function bodies
    /// are left out.
    private func tree(at path: String, library: SavedLibrary) async throws -> Tree {
        if let tree = trees[path] { return tree }
        let folder = archives.folder(path)
        let (packages, files) = await Task.detached(priority: .userInitiated) {
            let paths = (FileManager.default.subpaths(atPath: folder.path) ?? []).sorted()
            func text(_ path: String) -> String? { try? String(contentsOf: folder.appending(path: path), encoding: .utf8) }
            let manifests = paths.filter { ($0 as NSString).lastPathComponent == "Cargo.toml" }
                .reduce(into: [String: String]()) { $0[$1] = text($1) }
            let files = paths.filter { $0.hasSuffix(".rs") }.prefix(Self.maxFiles).compactMap { path in
                text(path).map { RustIndexer.index(source: $0, path: path, contentHash: "", readsBodies: false) }
            }
            return (CargoParser.packages(in: manifests), files)
        }.value
        if let tree = trees[path] { return tree }
        let index = WorkspaceIndex(capacity: Self.maxFiles)
        for file in files { await index.insert(file) }
        await index.setCargoPackages(packages)
        let tree = Tree(library: library, folder: folder, index: index, packages: packages)
        trees[path] = tree
        return tree
    }

    // MARK: - Downloading ahead

    /// Downloads the standard library and every main dependency that is fixed to a version, with the crates whose
    /// names they offer as their own. Returns the failures by crate.
    public func downloadDependencies(of summary: RustProjectSummary) async -> [String: String] {
        var failures: [String: String] = [:]
        var visited: Set<String> = []
        for package in summary.packages {
            let origin = origin(ofFile: package.id, in: summary)
            if case .release = origin.toolchain, visited.insert("std").inserted {
                do { _ = try await standardLibrary(for: origin) } catch { failures["std"] = error.localizedDescription }
            }
            for dependency in package.mainDependencies where dependency.directory == nil {
                await download(dependency.package, from: origin, hops: 0, visited: &visited, failures: &failures)
            }
        }
        return failures
    }

    private func download(
        _ package: String, from origin: Origin, hops: Int, visited: inout Set<String>, failures: inout [String: String]
    ) async {
        let name = CargoPackage.crateName(of: package)
        do {
            let locked = try await release(of: name, from: origin)
            guard hops <= Self.maxHops, visited.insert("\(locked.name) \(locked.version)").inserted else { return }
            let (tree, next) = try await crate(name, from: origin)
            for dependency in await tree.index.rustResolver.offeredCrates() {
                await download(dependency, from: next, hops: hops + 1, visited: &visited, failures: &failures)
            }
        } catch {
            // What a crate offers can be left out of a build, so only the project's own dependencies are reported.
            if hops == 0 { failures[package] = error.localizedDescription }
        }
    }
}
