import Foundation

/// A saved index, so a workspace opens with its symbols ready. It is a cache: a file that is missing, damaged,
/// or from another version or revision is ignored and the workspace is indexed again.
struct PersistedWorkspaceIndex: Codable, Sendable {
    /// Raised whenever the stored shape, or what an indexer records, changes.
    static let currentSchemaVersion = 7

    let schemaVersion: Int
    let workspaceKey: String
    let revision: String
    let files: [FileIndexSnapshot]

    init(workspaceKey: String, revision: String, files: [FileIndexSnapshot]) {
        schemaVersion = Self.currentSchemaVersion
        self.workspaceKey = workspaceKey
        self.revision = revision
        self.files = files
    }

    static func read(from url: URL, workspaceKey: String, revision: String) -> PersistedWorkspaceIndex? {
        guard let compressed = try? Data(contentsOf: url),
              let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data,
              let index = try? JSONDecoder().decode(PersistedWorkspaceIndex.self, from: data),
              index.schemaVersion == currentSchemaVersion, index.workspaceKey == workspaceKey,
              index.revision == revision else { return nil }
        return index
    }

    /// Replaces the file in one step, so a failed write leaves the last good index in place.
    func write(to url: URL) throws {
        let data = try (JSONEncoder().encode(self) as NSData).compressed(using: .lzfse) as Data
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
