import Foundation

/// Archives built in a test, in the two formats that package registries serve.
enum ArchiveFixture {
    /// A `.tar.gz` with these files, by path.
    static func tarGz(_ files: [String: String]) -> Data {
        let tar = tar(files.sorted { $0.key < $1.key }.map { ($0.key, Data($0.value.utf8)) })
        let deflated = try! (tar as NSData).compressed(using: .zlib) as Data
        return Data([0x1F, 0x8B, 8, 0, 0, 0, 0, 0, 0, 3]) + deflated + Data(count: 8)
    }

    /// A `.tar` with these files in order.
    static func tar(_ files: [(path: String, body: Data)]) -> Data {
        var tar = Data()
        for (path, body) in files {
            var header = Data(count: 512)
            func put(_ value: String, at offset: Int) { header.replaceSubrange(offset..<offset + value.utf8.count, with: Data(value.utf8)) }
            // Names over 100 bytes go in part to the prefix field.
            let name = path.utf8.count > 100 ? (path as NSString).lastPathComponent : path
            put(name, at: 0)
            if name != path { put((path as NSString).deletingLastPathComponent, at: 345) }
            put("0000644\0", at: 100)
            put(String(format: "%011o\0", body.count), at: 124)
            put("0", at: 156)
            put("ustar\0", at: 257)
            tar += header + body + Data(count: (512 - body.count % 512) % 512)
        }
        return tar + Data(count: 1024)
    }

    /// A ZIP whose files are stored without compression.
    static func zip(_ files: [String: String]) -> Data {
        func number(_ value: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(value >> (8 * $0) & 0xFF) }) }
        var data = Data()
        var directory = Data()
        for (path, text) in files.sorted(by: { $0.key < $1.key }) {
            let body = Data(text.utf8)
            let name = Data(path.utf8)
            let sizes = number(0, 4) + number(body.count, 4) + number(body.count, 4) + number(name.count, 2)
            directory += number(0x0201_4B50, 4) + number(20, 2) + number(20, 2) + number(0, 8) + sizes + number(0, 12)
                + number(data.count, 4) + name
            data += number(0x0403_4B50, 4) + number(20, 2) + number(0, 8) + sizes + number(0, 2) + name + body
        }
        return data + directory + number(0x0605_4B50, 4) + number(0, 4) + number(files.count, 2) + number(files.count, 2)
            + number(directory.count, 4) + number(data.count, 4) + number(0, 2)
    }
}

/// The line of a downloaded file that a lookup leads to, for short checks.
extension LibraryLookupLine {
    init(fileURL: URL, offset: Int) throws {
        let text = try String(contentsOf: fileURL, encoding: .utf8) as NSString
        self = text.substring(with: text.lineRange(for: NSRange(location: offset, length: 0)))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

typealias LibraryLookupLine = String
