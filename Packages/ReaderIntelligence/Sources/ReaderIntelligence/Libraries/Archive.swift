import Foundation

/// A file read out of an archive.
public struct ArchiveEntry: Hashable, Sendable {
    public let path: String
    public let data: Data
}

public enum ArchiveError: LocalizedError, Equatable, Sendable {
    case malformed(String)
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .malformed(let reason): reason
        case .tooLarge: "The archive is larger than this reader accepts."
        }
    }
}

/// Limits that keep a hostile or damaged archive from exhausting memory or disk.
public struct ArchiveLimits: Sendable {
    public var maxEntrySize: Int
    public var maxTotalSize: Int
    public var maxEntries: Int

    public static let standard = ArchiveLimits(maxEntrySize: 16 << 20, maxTotalSize: 256 << 20, maxEntries: 50_000)

    public init(maxEntrySize: Int, maxTotalSize: Int, maxEntries: Int) {
        self.maxEntrySize = maxEntrySize
        self.maxTotalSize = maxTotalSize
        self.maxEntries = maxEntries
    }
}

enum ArchivePath {
    /// A relative path with no empty, `.` or `..` components, or `nil` for anything that could escape the
    /// directory an archive is extracted into.
    static func safe(_ raw: String) -> String? {
        guard !raw.isEmpty, !raw.hasPrefix("/"), !raw.contains("\\"), !raw.contains("\0") else { return nil }
        let parts = raw.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        return parts.joined(separator: "/")
    }

    /// Writes a file under `directory`, creating its folders. `path` must come from `safe`.
    static func write(_ data: Data, to path: String, in directory: URL) throws {
        let target = directory.appending(path: path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: target)
    }
}
