import Foundation

public enum ReferenceKind: String, Hashable, Codable, Sendable {
    case typeReference
    case call
    case memberAccess
    case importModule
    case macroUse
    case resourceLiteral
    case identifier
}

public struct SymbolReference: Hashable, Codable, Sendable {
    public let name: String
    public let filePath: String
    public let range: SourceRange
    public let enclosingSymbol: String?
    public let kind: ReferenceKind
    public let qualifier: String?

    public init(
        name: String,
        filePath: String,
        range: SourceRange,
        enclosingSymbol: String? = nil,
        kind: ReferenceKind = .identifier,
        qualifier: String? = nil
    ) {
        self.name = name
        self.filePath = filePath
        self.range = range
        self.enclosingSymbol = enclosingSymbol
        self.kind = kind
        self.qualifier = qualifier
    }
}

extension SymbolReference {
    /// By file, in the order people sort file names, and then by position.
    static func isOrderedBefore(_ first: SymbolReference, _ second: SymbolReference) -> Bool {
        first.filePath == second.filePath
            ? first.range.offset < second.range.offset
            : first.filePath.localizedStandardCompare(second.filePath) == .orderedAscending
    }
}
