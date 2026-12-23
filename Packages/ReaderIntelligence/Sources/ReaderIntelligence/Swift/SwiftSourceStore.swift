import Foundation

/// Opens the open-source declarations of standard Swift types. A file is downloaded once and then kept, so it
/// stays readable offline.
public struct SwiftSourceStore: Sendable {
    private static let maxFileBytes = 4 << 20

    private let directory: URL
    private let transport: any SourceTransport

    public init(directory: URL, transport: any SourceTransport) {
        self.directory = directory
        self.transport = transport
    }

    struct Unavailable: LocalizedError {
        let errorDescription: String?
    }

    func location(of file: SwiftSourceFile) async throws -> LibraryLocation {
        let local = directory.appending(path: "\(file.repository)/\(SwiftSourceFile.release)/\(file.path)")
        let saved = try? String(contentsOf: local, encoding: .utf8)
        let offset: Int
        if let position = saved.flatMap(file.declarationOffset) {
            offset = position
        } else {
            offset = try await download(file, to: local)
        }
        return LibraryLocation(
            fileURL: local, offset: offset, kind: file.isTemplate ? .template : .source, packageName: file.moduleName,
            version: SwiftSourceFile.release, license: SwiftSourceFile.license
        )
    }

    private func download(_ file: SwiftSourceFile, to local: URL) async throws -> Int {
        let response = try await transport.get(file.remoteURL, maxBytes: Self.maxFileBytes)
        guard response.isSuccess else {
            throw Unavailable(errorDescription: "The server returned status \(response.status).")
        }
        // Several declarations share a file, so one without this declaration must not replace a saved copy.
        guard let text = String(data: response.data, encoding: .utf8), let offset = file.declarationOffset(in: text) else {
            throw Unavailable(errorDescription: "The pinned file contains no matching declaration.")
        }
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try response.data.write(to: local, options: .atomic)
        return offset
    }
}
