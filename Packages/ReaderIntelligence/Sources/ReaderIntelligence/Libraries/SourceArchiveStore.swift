import Foundation

/// Where a name outside the workspace leads.
public enum LibraryLookup: Hashable, Sendable {
    case found(LibraryLocation)
    /// Says what is missing and what would help.
    case unavailable(reason: String)
}

/// What is known of a library whose source is on this device.
struct SavedLibrary: Codable, Hashable, Sendable {
    let name: String
    let version: String
    let license: String
}

/// Why a library cannot be read, in a sentence for the reader.
struct LibraryUnavailable: LocalizedError, Hashable {
    let reason: String
    var errorDescription: String? { reason }
}

/// Unpacked source archives of libraries. An archive is checked before it is opened, nothing in it is ever run, and
/// its folder is either complete or absent.
actor SourceArchiveStore {
    /// Written last, so a folder that has it is complete.
    private static let marker = ".library.json"

    nonisolated let directory: URL
    private let transport: any SourceTransport
    private var downloads: [String: Task<SavedLibrary, any Error>] = [:]

    init(directory: URL, transport: any SourceTransport) {
        self.directory = directory
        self.transport = transport
    }

    /// - Parameter path: A path that `library` accepted.
    nonisolated func folder(_ path: String) -> URL { directory.appending(path: path, directoryHint: .isDirectory) }

    private func saved(at path: String) -> SavedLibrary? {
        (try? Data(contentsOf: folder(path).appending(path: Self.marker)))
            .flatMap { try? JSONDecoder().decode(SavedLibrary.self, from: $0) }
    }

    func isSaved(_ path: String) -> Bool { ArchivePath.safe(path) == path && saved(at: path) != nil }

    /// The library in a folder, downloaded unless it is already there. Concurrent requests share one download.
    ///
    /// - Parameters:
    ///   - path: Where the library is kept. It is made of names and versions that the opened project states, so one
    ///     that leads out of the store's folder is refused.
    ///   - download: Fetches and checks the archive, and returns the files worth keeping by relative path.
    func library(
        at path: String,
        download: @escaping @Sendable (SourceDownloader) async throws -> (SavedLibrary, [ArchiveEntry])
    ) async throws -> SavedLibrary {
        guard ArchivePath.safe(path) == path else {
            throw LibraryUnavailable(reason: "The project names a library in a way that this reader does not accept: '\(path)'.")
        }
        if let running = downloads[path] { return try await running.value }
        if let saved = saved(at: path) { return saved }
        let folder = folder(path)
        let task = Task { [transport] in
            let (library, files) = try await download(SourceDownloader(transport: transport))
            try Self.write(library, files, to: folder)
            return library
        }
        downloads[path] = task
        defer { downloads[path] = nil }
        return try await task.value
    }

    /// Unpacks beside the destination and moves the folder into place, so a failure never leaves part of a library.
    private static func write(_ library: SavedLibrary, _ files: [ArchiveEntry], to folder: URL) throws {
        let manager = FileManager.default
        let parent = folder.deletingLastPathComponent()
        let staging = parent.appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        for file in files { try ArchivePath.write(file.data, to: file.path, in: staging) }
        try JSONEncoder().encode(library).write(to: staging.appending(path: marker))
        try? manager.removeItem(at: folder)
        try manager.moveItem(at: staging, to: folder)
    }
}

/// Fetches archives and explains what went wrong when it cannot.
struct SourceDownloader: Sendable {
    let transport: any SourceTransport

    /// - Parameter name: What is downloaded, for the reader, such as `serde 1.0.200`.
    func data(from address: String, maxBytes: Int, name: String) async throws -> Data {
        guard let url = URL(string: address) else { throw LibraryUnavailable(reason: "\(name) has no valid address.") }
        let response: SourceResponse
        do {
            response = try await transport.get(url, maxBytes: maxBytes)
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw LibraryUnavailable(reason: "\(name) is larger than this reader accepts.")
        } catch {
            // Some of the system's messages end with a period, and others do not.
            let cause = error.localizedDescription.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            throw LibraryUnavailable(
                reason: "\(name) is not downloaded yet and could not be fetched: \(cause). "
                    + "Connect once to download it. It stays readable offline afterwards."
            )
        }
        guard response.isSuccess else {
            throw LibraryUnavailable(reason: "\(url.host() ?? "The server") has no \(name) (status \(response.status)).")
        }
        return response.data
    }

    /// Stops unless the data has the digest that was published for it.
    func check(_ data: Data, sha256: String, name: String) throws {
        guard ContentHash.hex(of: data) == sha256.lowercased() else {
            throw LibraryUnavailable(reason: "\(name) does not match its published SHA-256, so it was discarded.")
        }
    }
}
