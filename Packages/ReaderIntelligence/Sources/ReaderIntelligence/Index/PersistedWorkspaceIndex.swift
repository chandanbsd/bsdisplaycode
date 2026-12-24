import Foundation

/// A saved index, so a workspace opens with its symbols ready. It is a cache: a file that is missing, damaged,
/// or from another version or revision is ignored and the workspace is indexed again.
///
/// The file is a series of compressed JSON chunks, each after its length: first what the index is of, then a few
/// source files at a time. Encoding a large index whole would take several times the memory of the index itself.
struct PersistedWorkspaceIndex: Sendable {
    /// Raised whenever the stored shape, or what an indexer records, changes.
    static let currentSchemaVersion = 11

    private static let filesPerChunk = 32

    private struct Header: Codable {
        let schemaVersion: Int
        let workspaceKey: String
        let revision: String
        /// So a file that lost its end is not taken for a whole one.
        let fileCount: Int
    }

    let workspaceKey: String
    let revision: String
    let files: [FileIndexSnapshot]

    static func read(from url: URL, workspaceKey: String, revision: String) -> PersistedWorkspaceIndex? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        var position = data.startIndex
        guard let header: Header = nextChunk(in: data, at: &position), header.schemaVersion == currentSchemaVersion,
              header.workspaceKey == workspaceKey, header.revision == revision else { return nil }
        var files: [FileIndexSnapshot] = []
        while position < data.endIndex {
            guard let chunk: [FileIndexSnapshot] = nextChunk(in: data, at: &position) else { return nil }
            files += chunk
        }
        guard files.count == header.fileCount else { return nil }
        return PersistedWorkspaceIndex(workspaceKey: workspaceKey, revision: revision, files: files)
    }

    /// Replaces the file in one step, so a failed write leaves the last good index in place.
    func write(to url: URL) throws {
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let draft = folder.appending(path: ".\(url.lastPathComponent)-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: draft) }
        try Data().write(to: draft)
        let output = try FileHandle(forWritingTo: draft)
        defer { try? output.close() }
        let header = Header(
            schemaVersion: Self.currentSchemaVersion, workspaceKey: workspaceKey, revision: revision, fileCount: files.count
        )
        try output.write(contentsOf: Self.chunk(header))
        for start in stride(from: 0, to: files.count, by: Self.filesPerChunk) {
            try autoreleasepool {
                let chunk = Array(files[start..<min(start + Self.filesPerChunk, files.count)])
                try output.write(contentsOf: Self.chunk(chunk))
            }
        }
        try output.close()
        guard rename(draft.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    // MARK: - Chunks

    private static let lengthSize = MemoryLayout<UInt32>.size

    private static func chunk(_ value: some Encodable) throws -> Data {
        let body = try (JSONEncoder().encode(value) as NSData).compressed(using: .lzfse) as Data
        return withUnsafeBytes(of: UInt32(body.count).littleEndian) { Data($0) } + body
    }

    private static func nextChunk<Value: Decodable>(in data: Data, at position: inout Data.Index) -> Value? {
        autoreleasepool {
            guard position + lengthSize <= data.endIndex else { return nil }
            let length = data[position..<position + lengthSize].reversed().reduce(0) { $0 << 8 | Int($1) }
            let start = position + lengthSize
            guard start + length <= data.endIndex,
                  let body = try? (data.subdata(in: start..<start + length) as NSData).decompressed(using: .lzfse) as Data
            else { return nil }
            position = start + length
            return try? JSONDecoder().decode(Value.self, from: body)
        }
    }
}
