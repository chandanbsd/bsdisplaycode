import CryptoKit
import Foundation

/// SHA-256 digests as lowercase hexadecimal, used to recognise unchanged files and verify downloads.
public enum ContentHash {
    public static func hex(of text: String) -> String {
        hex(of: Data(text.utf8))
    }

    public static func hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
