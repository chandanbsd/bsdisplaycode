import Foundation

/// Reads the regular files of a `.tar.gz` archive, such as a Python source distribution.
public enum TarGzArchive {
    /// Calls `include` with each file's path and size, and returns the data of the ones it accepts.
    public static func extract(
        _ archive: Data, limits: ArchiveLimits = .standard, include: (String, Int) -> Bool
    ) throws -> [ArchiveEntry] {
        try extract(tar: gunzip(archive, maxOutput: limits.maxTotalSize), limits: limits, include: include)
    }

    /// Reads an archive that is not compressed, as packages on Hex are on the outside.
    static func extract(
        tar: Data, limits: ArchiveLimits = .standard, include: (String, Int) -> Bool
    ) throws -> [ArchiveEntry] {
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
