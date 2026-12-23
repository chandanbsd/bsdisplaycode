import Foundation

/// The part a span of source text plays. Each role has one color per theme in `baseline/design-system`.
public enum SyntaxRole: String, CaseIterable, Codable, Sendable {
    case keyword
    case controlKeyword
    case directive
    case string
    case number
    case comment
    case type
    case method
    case identifier
    case text
}

/// A colored run of source text in UTF-16 units. The C# highlighter writes the same shape as JSON.
public struct HighlightSpan: Hashable, Sendable {
    public let offset: Int
    public let length: Int
    public let role: SyntaxRole
    /// Whether tapping the span looks up a definition.
    public let isLink: Bool

    public init(offset: Int, length: Int, role: SyntaxRole, isLink: Bool = false) {
        self.offset = offset
        self.length = length
        self.role = role
        self.isLink = isLink
    }

    init(_ range: SourceRange, role: SyntaxRole, isLink: Bool = false) {
        self.init(offset: range.offset, length: range.length, role: role, isLink: isLink)
    }

    /// The same span as plain, untappable text.
    public var withoutLink: HighlightSpan {
        HighlightSpan(offset: offset, length: length, role: role)
    }
}

extension HighlightSpan: Decodable {
    private enum CodingKeys: String, CodingKey {
        case offset, length, role, isLink
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            offset: try container.decode(Int.self, forKey: .offset),
            length: try container.decode(Int.self, forKey: .length),
            role: try container.decode(SyntaxRole.self, forKey: .role),
            isLink: try container.decodeIfPresent(Bool.self, forKey: .isLink) ?? false
        )
    }
}
