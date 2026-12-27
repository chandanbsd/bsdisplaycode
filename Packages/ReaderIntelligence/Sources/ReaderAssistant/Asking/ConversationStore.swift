import CryptoKit
import Foundation

/// The saved conversations, one file for each, in a folder for each workspace.
public actor ConversationStore {
    private let directory: URL
    private let files = FileManager.default

    public init(directory: URL) {
        self.directory = directory
    }

    /// The conversations of a workspace, the latest first. A file that cannot be read is left alone.
    public func conversations(of workspace: String) -> [Conversation] {
        let urls = (try? files.contentsOfDirectory(at: folder(of: workspace), includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { url in
            guard url.pathExtension == "json", let data = try? Data(contentsOf: url) else { return nil }
            return try? JSONDecoder().decode(Conversation.self, from: data)
        }
        .sorted { $0.lastDate > $1.lastDate }
    }

    public func save(_ conversation: Conversation, of workspace: String) throws {
        let folder = folder(of: workspace)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        var options: Data.WritingOptions = .atomic
        #if os(iOS)
        options.insert(.completeFileProtectionUnlessOpen)
        #endif
        try JSONEncoder().encode(conversation).write(to: url(of: conversation.id, in: folder), options: options)
    }

    public func delete(_ id: Conversation.ID, of workspace: String) throws {
        try remove(url(of: id, in: folder(of: workspace)))
    }

    public func deleteAll(of workspace: String) throws { try remove(folder(of: workspace)) }

    public func deleteAll() throws {
        for url in try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) { try remove(url) }
    }

    /// Whether anything is saved, for any workspace.
    public var isEmpty: Bool {
        ((try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []).isEmpty
    }

    private func remove(_ url: URL) throws {
        if files.fileExists(atPath: url.path) { try files.removeItem(at: url) }
    }

    /// The key of a workspace can hold a path, so its hash names the folder.
    private func folder(of workspace: String) -> URL {
        let hash = SHA256.hash(data: Data(workspace.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return directory.appending(path: hash, directoryHint: .isDirectory)
    }

    private func url(of id: Conversation.ID, in folder: URL) -> URL {
        folder.appending(path: "\(id.uuidString).json")
    }
}
