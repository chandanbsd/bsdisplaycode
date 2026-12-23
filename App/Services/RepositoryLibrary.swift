import Foundation

struct SavedRepository: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let remote: URL
    var branch: String
    var revision: String
    /// The commit of each branch that was opened. Those can be read offline.
    var cachedRevisions: [String: String]

    var name: String {
        let name = remote.lastPathComponent
        return name.lowercased().hasSuffix(".git") ? String(name.dropLast(4)) : name
    }
}

/// The cloned repositories on this device.
///
/// Each has a folder that holds a bare clone in `Git`, the files of each opened commit in `Snapshots`, and
/// `Repository.json`, which is written last and makes the clone part of the library.
actor RepositoryLibrary {
    private static let manifestName = "Repository.json"
    /// Marks a finished snapshot. Raise the number when an export keeps other files than before, and snapshots are
    /// made again from the local clone. It sits outside the snapshot, so a repository cannot contain it.
    private static let exportMarker = "export-v4-"

    // Git blocks for as long as the network does, so it runs on its own queue and not on Swift's shared threads.
    private let queue = DispatchSerialQueue(label: "RepositoryLibrary", qos: .userInitiated)
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    private let files = FileManager.default

    // MARK: - The library

    /// The saved repositories by name. One whose manifest cannot be read is left alone and not listed, so it does not
    /// hide the others.
    func entries() throws -> [SavedRepository] {
        try folders().compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: Self.manifestName)) else { return nil }
            return try? JSONDecoder().decode(SavedRepository.self, from: data)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Deletes clones that never finished, such as when the app was closed during one.
    func removeUnfinishedClones() throws {
        for folder in try folders() where !files.fileExists(atPath: folder.appending(path: Self.manifestName).path) {
            try files.removeItem(at: folder)
        }
    }

    private func folders() throws -> [URL] {
        let root = try StorageDirectory.repositories.create()
        return try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            .filter { UUID(uuidString: $0.lastPathComponent) != nil }
    }

    func remove(_ saved: SavedRepository) throws {
        try files.removeItem(at: folder(of: saved.id))
    }

    // MARK: - Cloning and branches

    /// Clones a public repository, or returns the saved copy when there is one.
    func clone(_ address: String) throws -> SavedRepository {
        let remote = try Self.remote(from: address)
        if let saved = try entries().first(where: { $0.remote == remote }) { return saved }

        _ = try StorageDirectory.repositories.create()
        let id = UUID()
        let folder = folder(of: id)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            let git = try GitRepository.clone(remote, to: gitURL(in: folder))
            let branches = try git.branches()
            let preferred = [try git.defaultBranch(), "main", "master"].compactMap { $0 }
            guard let branch = preferred.first(where: branches.contains) ?? branches.first else {
                throw ReaderError("This repository has no branches to read.")
            }
            let revision = try git.revision(of: branch)
            try exportSnapshot(revision, in: folder)
            let saved = SavedRepository(
                id: id, remote: remote, branch: branch, revision: revision, cachedRevisions: [branch: revision]
            )
            try save(saved)
            return saved
        } catch {
            try? files.removeItem(at: folder)
            throw error
        }
    }

    private static func remote(from address: String) throws -> URL {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https", url.host() != nil, url.user() == nil, url.password() == nil,
              url.query() == nil, url.fragment() == nil, !["", "/"].contains(url.lastPathComponent) else {
            throw ReaderError("Enter a public HTTPS Git clone URL.")
        }
        return url
    }

    /// Branches of the clone, with those that were opened before and have since left the remote.
    func branches(of saved: SavedRepository) throws -> [String] {
        let remote = try git(of: saved).branches()
        return Set(remote).union(saved.cachedRevisions.keys).union([saved.branch])
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func fetch(_ saved: SavedRepository) throws {
        try git(of: saved).fetch()
    }

    /// Makes a branch the current one. A branch opened before stays at the commit it was read at.
    func select(_ branch: String, in saved: SavedRepository) throws -> SavedRepository {
        try open(branch, at: saved.cachedRevisions[branch] ?? git(of: saved).revision(of: branch), in: saved)
    }

    /// Moves the current branch to the remote's latest commit, including after a force push.
    func pull(_ saved: SavedRepository) throws -> SavedRepository {
        let git = git(of: saved)
        try git.fetch()
        return try open(saved.branch, at: git.revision(of: saved.branch), in: saved)
    }

    private func open(_ branch: String, at revision: String, in saved: SavedRepository) throws -> SavedRepository {
        let folder = folder(of: saved.id)
        try exportSnapshot(revision, in: folder)
        var updated = saved
        updated.branch = branch
        updated.revision = revision
        updated.cachedRevisions[branch] = revision
        try save(updated)
        discardSnapshots(in: folder, except: Set(updated.cachedRevisions.values))
        return updated
    }

    func workspace(for saved: SavedRepository) throws -> SourceWorkspace {
        let folder = folder(of: saved.id)
        try exportSnapshot(saved.revision, in: folder)
        return try SourceWorkspace(root: snapshotURL(saved.revision, in: folder), origin: .repository(saved))
    }

    // MARK: - Files on disk

    private func folder(of id: UUID) -> URL {
        StorageDirectory.repositories.url.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    private func gitURL(in folder: URL) -> URL {
        folder.appending(path: "Git", directoryHint: .isDirectory)
    }

    private func git(of saved: SavedRepository) -> GitRepository {
        GitRepository(url: gitURL(in: folder(of: saved.id)))
    }

    private func snapshotURL(_ revision: String, in folder: URL) -> URL {
        folder.appending(path: "Snapshots/\(revision)", directoryHint: .isDirectory)
    }

    private func markerURL(_ revision: String, in folder: URL) -> URL {
        folder.appending(path: Self.exportMarker + revision)
    }

    /// Writes a commit's files, unless they are there already. The files are written beside their destination and
    /// then moved, so a snapshot is always complete.
    private func exportSnapshot(_ revision: String, in folder: URL) throws {
        let snapshot = snapshotURL(revision, in: folder)
        let marker = markerURL(revision, in: folder)
        if files.fileExists(atPath: snapshot.path), files.fileExists(atPath: marker.path) { return }

        let temporary = snapshot.deletingLastPathComponent().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: temporary) }
        try GitRepository(url: gitURL(in: folder)).export(revision, to: temporary)
        if files.fileExists(atPath: snapshot.path) {
            _ = try files.replaceItemAt(snapshot, withItemAt: temporary)
        } else {
            try files.moveItem(at: temporary, to: snapshot)
        }
        try Data().write(to: marker, options: .atomic)
    }

    /// Frees the space of commits no branch is at any more. One that cannot be deleted is tried again next time.
    private func discardSnapshots(in folder: URL, except revisions: Set<String>) {
        let snapshots = try? files.contentsOfDirectory(
            at: folder.appending(path: "Snapshots"), includingPropertiesForKeys: nil
        )
        for snapshot in snapshots ?? [] where !revisions.contains(snapshot.lastPathComponent) {
            try? files.removeItem(at: snapshot)
            try? files.removeItem(at: markerURL(snapshot.lastPathComponent, in: folder))
        }
    }

    private func save(_ saved: SavedRepository) throws {
        let manifest = folder(of: saved.id).appending(path: Self.manifestName)
        try JSONEncoder().encode(saved).write(to: manifest, options: .atomic)
    }
}
