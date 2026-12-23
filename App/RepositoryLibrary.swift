import Foundation
import ReaderIntelligence

struct SavedRepository: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    let remote: URL
    var branch: String
    var revision: String
    var cachedRevisions: [String: String]

    var name: String {
        remote.pathExtension.caseInsensitiveCompare("git") == .orderedSame
            ? remote.deletingPathExtension().lastPathComponent : remote.lastPathComponent
    }
}

enum ReaderError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }
}

actor RepositoryLibrary {
    private let manager = FileManager.default
    private static let exportMarker = "export-v4-"

    private var directory: URL {
        get throws {
            let support = try manager.url(
                for: .applicationSupportDirectory, in: .userDomainMask,
                appropriateFor: nil, create: true
            )
            let library = support.appending(path: "Repositories", directoryHint: .isDirectory)
            try manager.createDirectory(at: library, withIntermediateDirectories: true)
            var cache = library
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try cache.setResourceValues(options)
            return library
        }
    }

    func entries() throws -> [SavedRepository] {
        try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .compactMap { location in
                guard UUID(uuidString: location.lastPathComponent) != nil else { return nil }
                let manifest = location.appending(path: "Repository.json")
                guard manager.fileExists(atPath: manifest.path) else { return nil }
                return try JSONDecoder().decode(SavedRepository.self, from: Data(contentsOf: manifest))
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func clone(_ input: String) throws -> SavedRepository {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let remote = URL(string: input), remote.scheme?.lowercased() == "https",
              remote.host != nil, remote.user == nil, remote.password == nil,
              remote.query == nil, remote.fragment == nil, !remote.lastPathComponent.isEmpty,
              remote.lastPathComponent != "/" else {
            throw ReaderError.message("Enter a public HTTPS Git clone URL.")
        }

        if let saved = try entries().first(where: { $0.remote == remote }) {
            return saved
        }

        let id = UUID()
        let location = try directory.appending(path: id.uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: location, withIntermediateDirectories: false)

        do {
            let git = gitPath(location)
            try check(reader_clone(remote.absoluteString, git))
            let available = try branches(at: location)
            let preferred = try value { reader_default_branch(git, $0) }
            guard let branch = [preferred, "main", "master"].first(where: available.contains) ?? available.first else {
                throw ReaderError.message("This repository has no branches to read.")
            }
            let revision = try resolve(branch, location: location)
            try export(revision, location: location)
            let saved = SavedRepository(
                id: id, remote: remote, branch: branch, revision: revision,
                cachedRevisions: [branch: revision]
            )
            try save(saved, at: location)
            return saved
        } catch {
            try? manager.removeItem(at: location)
            throw error
        }
    }

    func availableBranches(for saved: SavedRepository, refresh: Bool) throws -> [String] {
        let location = try location(of: saved)
        if refresh {
            try check(reader_fetch(gitPath(location)))
        }
        return Array(Set(try branches(at: location))
            .union(saved.cachedRevisions.keys)
            .union([saved.branch]))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func select(_ branch: String, in saved: SavedRepository, pull: Bool) throws -> SavedRepository {
        let location = try location(of: saved)
        if pull {
            try check(reader_fetch(gitPath(location)))
        }
        let revision: String
        if !pull, let cached = saved.cachedRevisions[branch] {
            revision = cached
        } else {
            revision = try resolve(branch, location: location)
        }

        try export(revision, location: location)
        var updated = saved
        updated.branch = branch
        updated.revision = revision
        updated.cachedRevisions[branch] = revision
        try save(updated, at: location)
        try? discardOldCopies(at: location, retaining: Set(updated.cachedRevisions.values))
        return updated
    }

    func open(_ saved: SavedRepository) throws -> SourceWorkspace {
        let location = try location(of: saved)
        let root = snapshot(saved.revision, location: location)
        try export(saved.revision, location: location)
        return try SourceWorkspace.read(root, origin: .repository(saved))
    }

    func remove(_ saved: SavedRepository) throws {
        try manager.removeItem(at: location(of: saved))
    }

    private func location(of saved: SavedRepository) throws -> URL {
        try directory.appending(path: saved.id.uuidString, directoryHint: .isDirectory)
    }

    private func gitPath(_ location: URL) -> String {
        location.appending(path: "Git", directoryHint: .isDirectory).path
    }

    private func snapshot(_ revision: String, location: URL) -> URL {
        location.appending(path: "Snapshots", directoryHint: .isDirectory)
            .appending(path: revision, directoryHint: .isDirectory)
    }

    private func resolve(_ branch: String, location: URL) throws -> String {
        let revision = try value { reader_revision(gitPath(location), branch, $0) }
        guard (revision.count == 40 || revision.count == 64),
              revision.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else {
            throw ReaderError.message("Git returned an invalid commit identifier.")
        }
        return revision
    }

    private func branches(at location: URL) throws -> [String] {
        try value { reader_branches(gitPath(location), $0) }
            .split(separator: "\n")
            .map(String.init)
    }

    private func export(_ revision: String, location: URL) throws {
        let root = snapshot(revision, location: location)
        // Re-export snapshots created before Java support from their local Git objects once.
        // The marker sits outside the checkout so repository files cannot forge it.
        let marker = location.appending(path: Self.exportMarker + revision)
        if manager.fileExists(atPath: root.path), manager.fileExists(atPath: marker.path) { return }

        let temporary = root.deletingLastPathComponent()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try manager.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: temporary) }

        try check(reader_export(gitPath(location), revision, temporary.path) { prefix, name in
            guard let prefix, let name,
                  let directory = String(validatingUTF8: prefix),
                  let file = String(validatingUTF8: name) else { return 0 }
            return LanguageRegistry.builtIn.shouldExport(relativePath: directory + file) ? 1 : 0
        })
        if manager.fileExists(atPath: root.path) {
            _ = try manager.replaceItemAt(root, withItemAt: temporary)
        } else {
            try manager.moveItem(at: temporary, to: root)
        }
        try Data().write(to: marker, options: .atomic)
    }

    private func discardOldCopies(at location: URL, retaining revisions: Set<String>) throws {
        let folders = try manager.contentsOfDirectory(
            at: location.appending(path: "Snapshots"), includingPropertiesForKeys: nil
        )
        for folder in folders where !revisions.contains(folder.lastPathComponent) {
            try manager.removeItem(at: folder)
            try? manager.removeItem(at: location.appending(path: Self.exportMarker + folder.lastPathComponent))
        }
    }

    private func save(_ saved: SavedRepository, at location: URL) throws {
        try JSONEncoder().encode(saved).write(
            to: location.appending(path: "Repository.json"), options: .atomic
        )
    }

    private func value(
        _ operation: (UnsafeMutablePointer<UnsafeMutablePointer<CChar>?>) -> UnsafeMutablePointer<CChar>?
    ) throws -> String {
        var output: UnsafeMutablePointer<CChar>?
        defer { reader_dispose(output) }
        try check(operation(&output))
        return output.flatMap { String(validatingUTF8: $0) } ?? ""
    }

    private func check(_ error: UnsafeMutablePointer<CChar>?) throws {
        guard let error else { return }
        defer { reader_dispose(error) }
        throw ReaderError.message(String(cString: error))
    }
}
