import Foundation

/// Source archives of Java libraries, downloaded from Maven Central when the reader asks and kept offline.
public struct JavaSourceStore: Sendable {
    private static let maxArchiveBytes = 32 << 20
    private static let limits = ArchiveLimits(maxEntrySize: 4 << 20, maxTotalSize: 128 << 20, maxEntries: 20_000)

    private let directory: URL
    private let transport: any SourceTransport

    public init(directory: URL, transport: any SourceTransport) {
        self.directory = directory
        self.transport = transport
    }

    public enum Failure: LocalizedError {
        case unavailable(JavaRelease)
        case noSources(JavaRelease)

        public var errorDescription: String? {
            switch self {
            case .unavailable(let release):
                "Maven Central has no readable source archive for \(release.module) \(release.version). "
                    + "Local reading is still available."
            case .noSources(let release):
                "No usable Java sources were found in the archive of \(release.module) \(release.version)."
            }
        }
    }

    public func isSaved(_ release: JavaRelease) -> Bool {
        FileManager.default.fileExists(atPath: folder(for: release).path)
    }

    public func download(_ release: JavaRelease) async throws {
        guard !isSaved(release) else { return }
        let response = try await transport.get(release.sourceURL, maxBytes: Self.maxArchiveBytes)
        guard response.isSuccess else { throw Failure.unavailable(release) }

        // Unpacked beside its destination and then moved, so a failure never leaves part of a library.
        let manager = FileManager.default
        let staging = directory.appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        let archive: ZipArchive
        do {
            archive = try ZipArchive(data: response.data, limits: Self.limits)
        } catch is ArchiveError {
            throw Failure.unavailable(release)
        }
        let count = try archive.extract(to: staging) { $0.hasSuffix(".java") }
        guard count > 0 else { throw Failure.noSources(release) }
        try manager.moveItem(at: staging, to: folder(for: release))
    }

    /// The absolute paths of a saved library's Java files.
    func files(of release: JavaRelease) -> [String] {
        // Built on the folder's own path, because the index matches a file to its library by that prefix.
        let folder = folder(for: release).path
        return (FileManager.default.subpaths(atPath: folder) ?? [])
            .filter { $0.hasSuffix(".java") }.sorted().map { "\(folder)/\($0)" }
    }

    func folder(for release: JavaRelease) -> URL {
        directory.appending(path: ContentHash.hex(of: release.sourceURL.absoluteString), directoryHint: .isDirectory)
    }
}
