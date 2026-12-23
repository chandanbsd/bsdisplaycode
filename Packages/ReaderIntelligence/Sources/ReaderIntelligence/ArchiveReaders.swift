import Compression
import Foundation

/// A file read out of an archive.
public struct ArchiveEntry: Hashable, Sendable {
    public let path: String
    public let data: Data
}

public enum ArchiveError: Error, Equatable, Sendable {
    case malformed(String)
    case tooLarge
}

/// Limits that keep a hostile or damaged archive from exhausting memory or disk.
public struct ArchiveLimits: Sendable {
    public var maxEntrySize: Int
    public var maxTotalSize: Int
    public var maxEntries: Int

    public static let `default` = ArchiveLimits(maxEntrySize: 16 << 20, maxTotalSize: 256 << 20, maxEntries: 50_000)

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
}

/// Raw DEFLATE (RFC 1951), which is what ZIP entries and the body of a gzip file contain.
enum Inflate {
    static func raw(_ input: Data, maxOutput: Int) throws -> Data {
        var stream = compression_stream(
            dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!, dst_size: 0,
            src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!, src_size: 0, state: nil
        )
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ArchiveError.malformed("The decompressor could not start.")
        }
        defer { compression_stream_destroy(&stream) }

        let chunk = 64 * 1024
        var buffer = [UInt8](repeating: 0, count: chunk)
        var output = Data()
        return try input.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Data in
            guard let base = bytes.bindMemory(to: UInt8.self).baseAddress else { return Data() }
            stream.src_ptr = base
            stream.src_size = input.count
            while true {
                let status: compression_status = buffer.withUnsafeMutableBufferPointer { destination in
                    stream.dst_ptr = destination.baseAddress!
                    stream.dst_size = chunk
                    return compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                let produced = chunk - stream.dst_size
                if produced > 0 {
                    output.append(buffer, count: produced)
                    if output.count > maxOutput { throw ArchiveError.tooLarge }
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    // No progress and no output means the input ended without a final block.
                    if produced == 0 && stream.src_size == 0 { throw ArchiveError.malformed("The compressed data is truncated.") }
                case COMPRESSION_STATUS_END:
                    return output
                default:
                    throw ArchiveError.malformed("The compressed data is damaged.")
                }
            }
        }
    }
}

/// Reads the files of a ZIP archive, such as a Python wheel. Entries are read on demand, so a caller can
/// skip everything it does not need. ZIP64 and encrypted entries are reported as unreadable.
public struct ZipArchive: Sendable {
    public struct Member: Hashable, Sendable {
        public let path: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
        let isEncrypted: Bool
    }

    private let data: Data
    public let members: [Member]
    private let limits: ArchiveLimits

    public init(data: Data, limits: ArchiveLimits = .default) throws {
        self.data = data
        self.limits = limits
        guard data.count >= 22 else { throw ArchiveError.malformed("The archive is too small to be a ZIP file.") }

        // The end-of-central-directory record is within the last 64 KiB plus its own 22 bytes.
        var eocd: Int?
        var cursor = data.count - 22
        let lowest = max(0, data.count - 22 - 65_535)
        while cursor >= lowest {
            if Self.u32(data, cursor) == 0x0605_4B50 {
                eocd = cursor
                break
            }
            cursor -= 1
        }
        guard let eocd else { throw ArchiveError.malformed("The ZIP directory is missing.") }
        let count = Int(Self.u16(data, eocd + 10))
        let directorySize = Int(Self.u32(data, eocd + 12))
        let directoryOffset = Int(Self.u32(data, eocd + 16))
        guard count != 0xFFFF, directoryOffset != 0xFFFF_FFFF, directorySize != 0xFFFF_FFFF else {
            throw ArchiveError.malformed("ZIP64 archives are not supported.")
        }
        guard count <= limits.maxEntries else { throw ArchiveError.tooLarge }
        guard directoryOffset >= 0, directoryOffset + directorySize <= data.count else {
            throw ArchiveError.malformed("The ZIP directory is out of range.")
        }

        var members: [Member] = []
        var position = directoryOffset
        for _ in 0..<count {
            guard position + 46 <= data.count, Self.u32(data, position) == 0x0201_4B50 else {
                throw ArchiveError.malformed("The ZIP directory is damaged.")
            }
            let flags = Self.u16(data, position + 8)
            let method = Self.u16(data, position + 10)
            let compressed = Int(Self.u32(data, position + 20))
            let uncompressed = Int(Self.u32(data, position + 24))
            let nameLength = Int(Self.u16(data, position + 28))
            let extraLength = Int(Self.u16(data, position + 30))
            let commentLength = Int(Self.u16(data, position + 32))
            let localOffset = Int(Self.u32(data, position + 42))
            guard position + 46 + nameLength <= data.count else { throw ArchiveError.malformed("A ZIP entry name is cut off.") }
            let nameBytes = data[(position + 46)..<(position + 46 + nameLength)]
            let name = String(decoding: nameBytes, as: UTF8.self)
            // Directories end in `/`. Unsafe names are dropped so they can never be extracted.
            if !name.hasSuffix("/"), let safe = ArchivePath.safe(name) {
                members.append(Member(
                    path: safe, method: method, compressedSize: compressed, uncompressedSize: uncompressed,
                    localHeaderOffset: localOffset, isEncrypted: flags & 1 != 0
                ))
            }
            position += 46 + nameLength + extraLength + commentLength
        }
        self.members = members
    }

    public func read(_ member: Member) throws -> Data {
        guard !member.isEncrypted else { throw ArchiveError.malformed("\(member.path) is encrypted.") }
        guard member.uncompressedSize <= limits.maxEntrySize else { throw ArchiveError.tooLarge }
        let header = member.localHeaderOffset
        guard header >= 0, header + 30 <= data.count, Self.u32(data, header) == 0x0403_4B50 else {
            throw ArchiveError.malformed("The header for \(member.path) is damaged.")
        }
        let nameLength = Int(Self.u16(data, header + 26))
        let extraLength = Int(Self.u16(data, header + 28))
        let start = header + 30 + nameLength + extraLength
        let end = start + member.compressedSize
        guard start >= 0, end <= data.count else { throw ArchiveError.malformed("\(member.path) is cut off.") }
        let slice = data.subdata(in: start..<end)
        switch member.method {
        case 0:
            return slice
        case 8:
            let result = try Inflate.raw(slice, maxOutput: limits.maxEntrySize)
            guard result.count == member.uncompressedSize else {
                throw ArchiveError.malformed("\(member.path) has an unexpected size.")
            }
            return result
        default:
            throw ArchiveError.malformed("\(member.path) uses an unsupported compression method.")
        }
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[data.startIndex + offset]) | UInt16(data[data.startIndex + offset + 1]) << 8
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(u16(data, offset)) | UInt32(u16(data, offset + 2)) << 16
    }
}

/// Reads the regular files of a `.tar.gz` archive, such as a Python source distribution.
public enum TarGzArchive {
    /// Calls `include` with each file's path and size, and returns the data of the ones it accepts.
    public static func extract(
        _ archive: Data, limits: ArchiveLimits = .default, include: (String, Int) -> Bool
    ) throws -> [ArchiveEntry] {
        let tar = try gunzip(archive, maxOutput: limits.maxTotalSize)
        var entries: [ArchiveEntry] = []
        var offset = 0
        var longName: String?
        var paxPath: String?
        var count = 0
        var extracted = 0

        while offset + 512 <= tar.count {
            let header = tar.subdata(in: offset..<(offset + 512))
            if header.allSatisfy({ $0 == 0 }) { break }
            count += 1
            guard count <= limits.maxEntries else { throw ArchiveError.tooLarge }

            let sizeText = String(decoding: header[124..<136], as: UTF8.self)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\0 "))
            guard let size = Int(sizeText, radix: 8), size >= 0 else { throw ArchiveError.malformed("A tar header is damaged.") }
            let typeflag = header[156]
            var name = cString(header[0..<100])
            if header[257..<262] == Data("ustar".utf8) {
                let prefix = cString(header[345..<500])
                if !prefix.isEmpty { name = prefix + "/" + name }
            }
            let bodyStart = offset + 512
            let bodyEnd = bodyStart + size
            guard bodyEnd <= tar.count else { throw ArchiveError.malformed("The tar archive is cut off.") }
            offset = bodyStart + ((size + 511) / 512) * 512

            switch typeflag {
            case UInt8(ascii: "L"):
                longName = cString(tar[bodyStart..<bodyEnd])
                continue
            case UInt8(ascii: "x"):
                paxPath = paxValue("path", in: tar[bodyStart..<bodyEnd])
                continue
            case UInt8(ascii: "g"):
                continue
            case 0, UInt8(ascii: "0"):
                let resolved = paxPath ?? longName ?? name
                paxPath = nil
                longName = nil
                guard let safe = ArchivePath.safe(resolved), size <= limits.maxEntrySize, include(safe, size) else { continue }
                extracted += size
                guard extracted <= limits.maxTotalSize else { throw ArchiveError.tooLarge }
                entries.append(ArchiveEntry(path: safe, data: tar.subdata(in: bodyStart..<bodyEnd)))
            default:
                paxPath = nil
                longName = nil
            }
        }
        return entries
    }

    static func gunzip(_ data: Data, maxOutput: Int) throws -> Data {
        guard data.count > 18, data[data.startIndex] == 0x1F, data[data.startIndex + 1] == 0x8B, data[data.startIndex + 2] == 8 else {
            throw ArchiveError.malformed("The file is not a gzip archive.")
        }
        let flags = data[data.startIndex + 3]
        var position = 10
        if flags & 0x04 != 0 {
            guard position + 2 <= data.count else { throw ArchiveError.malformed("The gzip header is cut off.") }
            position += 2 + Int(data[data.startIndex + position]) + Int(data[data.startIndex + position + 1]) << 8
        }
        for bit: UInt8 in [0x08, 0x10] where flags & bit != 0 {
            while position < data.count, data[data.startIndex + position] != 0 { position += 1 }
            position += 1
        }
        if flags & 0x02 != 0 { position += 2 }
        guard position < data.count else { throw ArchiveError.malformed("The gzip header is cut off.") }
        return try Inflate.raw(data.subdata(in: (data.startIndex + position)..<data.endIndex), maxOutput: maxOutput)
    }

    private static func cString(_ bytes: some DataProtocol) -> String {
        let trimmed = bytes.prefix { $0 != 0 }
        return String(decoding: Array(trimmed), as: UTF8.self)
    }

    /// One `length key=value\n` record of a pax extended header.
    private static func paxValue(_ key: String, in body: Data) -> String? {
        let text = String(decoding: body, as: UTF8.self)
        for record in text.split(separator: "\n") {
            guard let space = record.firstIndex(of: " ") else { continue }
            let pair = record[record.index(after: space)...]
            if pair.hasPrefix("\(key)=") { return String(pair.dropFirst(key.count + 1)) }
        }
        return nil
    }
}
