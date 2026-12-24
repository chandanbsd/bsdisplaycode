import Foundation
import ReaderIntelligence

/// Access to a folder the person chose in Files, held for as long as the value lives.
final class FolderAccess: Sendable {
    let url: URL
    private let isAccessing: Bool

    init(_ url: URL) {
        self.url = url
        isAccessing = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if isAccessing { url.stopAccessingSecurityScopedResource() }
    }
}

/// An open folder or repository snapshot, with the list of files it had when it was opened.
struct SourceWorkspace: Sendable {
    enum Origin: Sendable {
        case folder(FolderAccess)
        case repository(SavedRepository)
    }

    let origin: Origin
    let files: [SourceFile]
    private let directory: WorkspaceDirectory
    private let filesByPath: [String: SourceFile]

    init(root: URL, origin: Origin) throws {
        self.origin = origin
        directory = try WorkspaceDirectory(root: root)
        files = directory.paths.map { SourceFile(path: $0) }
        filesByPath = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
    }

    static func open(_ folder: FolderAccess) throws -> SourceWorkspace {
        try SourceWorkspace(root: folder.url, origin: .folder(folder))
    }

    var root: URL { directory.root }
    var name: String { repository?.name ?? root.lastPathComponent }

    var repository: SavedRepository? {
        if case .repository(let saved) = origin { return saved }
        return nil
    }

    /// The README at the top, or else the first file in a format the reader knows.
    var firstFile: SourceFile? {
        files.first { $0.path.lowercased() == "readme.md" } ?? files.first { $0.path.lowercased().hasPrefix("readme") }
            ?? files.first { $0.language != nil && !$0.path.hasPrefix(".") } ?? files.first
    }

    func file(at path: String) -> SourceFile? { filesByPath[path] }

    func url(of file: SourceFile) -> URL {
        file.external == nil ? directory.url(of: file.path) : URL(filePath: file.path)
    }

    func text(of file: SourceFile) throws -> String {
        try WorkspaceDirectory.text(of: url(of: file))
    }
}

extension SourceWorkspace: WorkspaceContents {
    var identity: WorkspaceIdentity {
        repository?.identity ?? WorkspaceIdentity(key: "folder/\(root.standardizedFileURL.path)", revision: nil)
    }

    var paths: [String] { directory.paths }
    func text(at path: String) throws -> String { try directory.text(at: path) }
    func size(of path: String) -> Int? { directory.size(of: path) }
}

extension SavedRepository {
    var identity: WorkspaceIdentity { WorkspaceIdentity(key: "repository/\(id.uuidString)", revision: revision) }
}
