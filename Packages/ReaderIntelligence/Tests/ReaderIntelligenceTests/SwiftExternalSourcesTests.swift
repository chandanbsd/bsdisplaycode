import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("SwiftExternalSources")
struct SwiftExternalSourcesTests {
    @Test("Maps core Swift stdlib, Concurrency, and Foundation types to Apache-2.0 upstream URLs")
    func mapsUpstreamSources() {
        let stringSpec = SwiftExternalSources.upstreamSource(for: "String")
        #expect(stringSpec?.moduleName == "Swift")
        #expect(stringSpec?.license == "Apache-2.0")
        #expect(stringSpec?.rawURL?.absoluteString.contains("swiftlang/swift") == true)

        let uuidSpec = SwiftExternalSources.upstreamSource(for: "UUID")
        #expect(uuidSpec?.moduleName == "Foundation")
        #expect(uuidSpec?.rawURL?.absoluteString.contains("swiftlang/swift-foundation") == true)

        let taskSpec = SwiftExternalSources.upstreamSource(for: "Task")
        #expect(taskSpec?.moduleName == "_Concurrency")

        #expect(SwiftExternalSources.upstreamSource(for: "MyCustomAppView") == nil)
    }

    @Test("Generates dynamic Apple Developer Documentation links from file imports")
    func documentationLinksFromImports() {
        let fallback = SwiftExternalSources.fallback(
            for: "View",
            importedModules: ["SwiftUI", "Foundation", "CustomLocalModule"]
        )
        #expect(fallback.reason.contains("SwiftUI"))
        #expect(fallback.reason.contains("proprietary"))
        #expect(fallback.documentationLinks.contains { $0.url.absoluteString == "https://developer.apple.com/documentation/swiftui/view" })
        #expect(fallback.documentationLinks.contains { $0.url.absoluteString == "https://developer.apple.com/documentation/foundation/view" })
        #expect(!fallback.documentationLinks.contains { $0.moduleName == "CustomLocalModule" })
        #expect(fallback.documentationLinks.contains { $0.url.absoluteString.contains("developer.apple.com/search/?q=View") })
    }

    @Test("Locates primary declaration offset inside upstream Swift source")
    func findsDeclarationOffset() throws {
        let source = """
        // License header
        extension String {
            var helper: Int { 0 }
        }
        @frozen
        public struct String {
            public init() {}
        }
        """
        let offset = try #require(SwiftExternalSources.declarationOffset(of: "String", in: source))
        let ns = source as NSString
        let lineText = ns.substring(from: offset)
        #expect(lineText.hasPrefix("@frozen\npublic struct String") || lineText.hasPrefix("public struct String"))
    }
}
