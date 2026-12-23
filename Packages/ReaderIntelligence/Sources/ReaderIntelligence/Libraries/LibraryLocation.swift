import Foundation

/// A place in downloaded library source, with what the reader should know about where it came from.
public struct LibraryLocation: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        /// The library's own code.
        case source
        /// A template the library's code is generated from.
        case template
        /// Declarations only, such as a typeshed stub.
        case interface
    }

    public let fileURL: URL
    public let offset: Int
    public let kind: Kind
    /// The library or distribution, such as `CPython` or `Foundation`.
    public let packageName: String
    public let version: String
    public let license: String
    /// Anything the reader should know about how this was chosen.
    public let note: String?

    public init(
        fileURL: URL, offset: Int, kind: Kind, packageName: String, version: String, license: String, note: String? = nil
    ) {
        self.fileURL = fileURL
        self.offset = offset
        self.kind = kind
        self.packageName = packageName
        self.version = version
        self.license = license
        self.note = note
    }
}
