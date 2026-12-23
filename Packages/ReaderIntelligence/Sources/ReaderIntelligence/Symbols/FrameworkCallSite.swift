import Foundation

/// A call whose first argument a framework rule may follow to a file, such as `Image("Logo")`.
public struct FrameworkCallSite: Hashable, Codable, Sendable {
    public let callName: String
    public let argumentLabel: String?
    /// `nil` when the argument is computed or interpolated rather than a plain string literal.
    public let literalValue: String?
    public let range: SourceRange
    public let filePath: String

    public init(
        callName: String, argumentLabel: String? = nil, literalValue: String?, range: SourceRange, filePath: String
    ) {
        self.callName = callName
        self.argumentLabel = argumentLabel
        self.literalValue = literalValue
        self.range = range
        self.filePath = filePath
    }
}
