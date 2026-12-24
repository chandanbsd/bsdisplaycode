import Foundation

/// Whether the reader lists a file of a project, as far as its path tells.
public enum FileVisibility: Hashable, Sendable {
    /// A format the reader knows.
    case shown
    /// Any other file, which is listed as plain text when `PlainText` accepts its contents.
    case shownIfText
    case hidden
}

/// Tells text that a person can read from everything else, for files whose name does not say.
public enum PlainText {
    /// How much of a file is looked at. Git decides by the same amount.
    public static let sampleSize = 8_000

    /// A larger file of no known format is data, such as a dump or a log, and too long to read on a page.
    static let maxFileSize = 2 << 20

    /// Longer marks come first, because the UTF-32 one starts with the UTF-16 one.
    static let byteOrderMarks: [(bytes: [UInt8], encoding: String.Encoding)] = [
        ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian), ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian),
        ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian), ([0xEF, 0xBB, 0xBF], .utf8),
    ]

    /// Whether a file is text, by its size and first bytes. Text has no zero bytes, except in the encodings that start
    /// with a byte order mark.
    public static func accepts(start: some Collection<UInt8>, fileSize: Int) -> Bool {
        guard fileSize <= maxFileSize else { return false }
        let start = start.prefix(sampleSize)
        return byteOrderMarks.contains { start.starts(with: $0.bytes) } || !start.contains(0)
    }

    static func accepts(contentsOf url: URL, fileSize: Int) -> Bool {
        guard fileSize <= maxFileSize, let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let start = try? file.read(upToCount: sampleSize) else { return fileSize == 0 }
        return accepts(start: start, fileSize: fileSize)
    }
}
