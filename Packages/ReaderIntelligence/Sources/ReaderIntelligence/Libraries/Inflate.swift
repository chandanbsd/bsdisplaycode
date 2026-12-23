import Compression
import Foundation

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
