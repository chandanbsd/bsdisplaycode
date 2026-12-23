import Foundation

public struct DocumentationLink: Identifiable, Hashable, Sendable {
    public let title: String
    public let url: URL

    public var id: URL { url }

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
}

/// What to offer for a symbol whose source the reader cannot show: the reason, and official documentation.
public struct ExternalSymbolFallback: Identifiable, Hashable, Sendable {
    public let symbolName: String
    public let reason: String
    public let links: [DocumentationLink]

    public var id: String { "\(symbolName):\(reason)" }

    public init(symbolName: String, reason: String, links: [DocumentationLink] = []) {
        self.symbolName = symbolName
        self.reason = reason
        self.links = links
    }
}
