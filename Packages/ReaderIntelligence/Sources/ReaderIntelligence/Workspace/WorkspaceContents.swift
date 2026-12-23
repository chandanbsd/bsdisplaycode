import Foundation

/// Tells one workspace, and one state of its files, from another between launches.
public struct WorkspaceIdentity: Hashable, Sendable {
    public let key: String
    /// The commit a Git snapshot was made from, whose files never change. `nil` for a folder, which can change at
    /// any time, so its files are read again to notice.
    public let revision: String?

    public init(key: String, revision: String?) {
        self.key = key
        self.revision = revision
    }
}

/// The files of an open folder or Git snapshot. Paths are relative to its root.
public protocol WorkspaceContents: Sendable {
    var identity: WorkspaceIdentity { get }
    var paths: [String] { get }
    func text(at path: String) throws -> String
    func size(of path: String) -> Int?
}
