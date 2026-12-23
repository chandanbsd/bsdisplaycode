import Foundation

/// UTF-16 offset/length range matching `NSString` and `UITextView`, plus 1-based line/column.
public struct SourceRange: Hashable, Codable, Sendable {
    public let offset: Int
    public let length: Int
    public let line: Int
    public let column: Int

    public init(offset: Int, length: Int, line: Int, column: Int) {
        self.offset = offset
        self.length = length
        self.line = line
        self.column = column
    }

    /// The offset just past the range.
    public var end: Int { offset + length }

    /// Whether an offset is in the range or right after it, where a tap at the end of a word lands.
    public func contains(utf16Offset: Int) -> Bool {
        utf16Offset >= offset && utf16Offset <= end
    }
}
