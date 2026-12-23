import Foundation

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

    public init(data: Data, limits: ArchiveLimits = .standard) throws {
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

    /// Writes the files that `include` accepts and returns how many there were.
    func extract(to directory: URL, include: (String) -> Bool) throws -> Int {
        var count = 0
        var totalSize = 0
        for member in members where include(member.path) {
            totalSize += member.uncompressedSize
            guard totalSize <= limits.maxTotalSize else { throw ArchiveError.tooLarge }
            try ArchivePath.write(try read(member), to: member.path, in: directory)
            count += 1
        }
        return count
    }

    private static func u16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[data.startIndex + offset]) | UInt16(data[data.startIndex + offset + 1]) << 8
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(u16(data, offset)) | UInt32(u16(data, offset + 2)) << 16
    }
}
