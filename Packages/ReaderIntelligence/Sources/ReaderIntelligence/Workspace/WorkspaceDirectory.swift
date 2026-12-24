import Foundation

/// The readable files under a folder, and their text. Files are only ever read.
public struct WorkspaceDirectory: Sendable {
    public struct Unreadable: LocalizedError {
        public var errorDescription: String? { "This folder could not be opened." }
    }

    public let root: URL
    /// Paths of the readable files relative to `root`, in the order people sort file names.
    public let paths: [String]

    /// Lists the folder. Symbolic links are not followed, because they can lead outside the folder the reader opened.
    public init(root: URL) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]
        // Relative URLs keep the paths free of the root, which the system may spell differently (`/private/var`).
        guard let items = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: Array(keys), options: .producesRelativePathURLs
        ) else { throw Unreadable() }
        var paths: [String] = []
        for case let item as URL in items {
            guard let values = try? item.resourceValues(forKeys: keys) else { continue }
            // The enumerator never enters a link. Skipping its descendants would skip the rest of its folder instead.
            if values.isSymbolicLink == true { continue }
            if values.isDirectory == true {
                let isEntered = LanguageRegistry.shouldEnterDirectory(
                    at: item.relativePath, isPackage: values.isPackage == true
                )
                if !isEntered || Self.isCache(root.appending(path: item.relativePath)) { items.skipDescendants() }
            } else if values.isRegularFile == true, LanguageRegistry.builtIn.isReadable(path: item.relativePath) {
                paths.append(item.relativePath)
            }
        }
        self.root = root
        self.paths = paths.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Tools mark folders they can make again with this file, as Cargo does with `target`.
    private static func isCache(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: "CACHEDIR.TAG").path)
    }

    public func url(of path: String) -> URL { root.appending(path: path) }

    public func text(at path: String) throws -> String { try Self.text(of: url(of: path)) }

    public func size(of path: String) -> Int? {
        try? url(of: path).resourceValues(forKeys: [.fileSizeKey]).fileSize
    }

    /// Longer marks come first, because the UTF-32 one starts with the UTF-16 one.
    private static let byteOrderMarks: [(bytes: [UInt8], encoding: String.Encoding)] = [
        ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian), ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian),
        ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian), ([0xEF, 0xBB, 0xBF], .utf8),
    ]

    /// Decodes a file by its byte order mark, or as UTF-8. A binary property list is shown as XML.
    public static func text(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        if data.starts(with: "bplist".utf8), let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            return String(decoding: xml, as: UTF8.self)
        }
        guard let mark = byteOrderMarks.first(where: { data.starts(with: $0.bytes) }) else {
            return String(decoding: data, as: UTF8.self)
        }
        let contents = data.dropFirst(mark.bytes.count)
        return String(data: contents, encoding: mark.encoding) ?? String(decoding: contents, as: UTF8.self)
    }
}
