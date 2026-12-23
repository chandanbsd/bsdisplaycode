import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("SwiftSourceStore")
struct SwiftSourceStoreTests {
    @Test("Maps standard library, concurrency and Foundation types to pinned open source")
    func catalog() throws {
        let string = try #require(SwiftSourceCatalog.file(declaring: "String"))
        #expect(string.moduleName == "Swift")
        #expect(string.remoteURL.absoluteString
            == "https://raw.githubusercontent.com/swiftlang/swift/swift-6.2-RELEASE/stdlib/public/core/String.swift")
        #expect(SwiftSourceCatalog.file(declaring: "UUID")?.repository == "swiftlang/swift-foundation")
        #expect(SwiftSourceCatalog.file(declaring: "Task")?.moduleName == "_Concurrency")
        #expect(SwiftSourceCatalog.file(declaring: "Int")?.isTemplate == true)
        #expect(SwiftSourceCatalog.file(declaring: "MyCustomAppView") == nil)
    }

    @Test("Finds the declaration and not a mention, an extension or a longer name")
    func declarationOffsets() throws {
        let string = try #require(SwiftSourceCatalog.file(declaring: "String"))
        let source = "/// struct String\nextension String {}\nstruct StringView {}\n@frozen\npublic struct String {}"
        let expected = (source as NSString).range(of: "public struct String {}").location
        #expect(string.declarationOffset(in: source) == expected)
        #expect(string.declarationOffset(in: "public struct StringView") == nil)
        // Integer types are generated from one template.
        #expect(SwiftSourceCatalog.file(declaring: "UInt")?.declarationOffset(in: "public struct ${Self}") == 0)
    }

    @Test("Downloads a file once and opens it offline afterwards")
    func offlineReading() async throws {
        let directory = try TemporaryDirectory()
        let transport = FakeTransport()
        let file = try #require(SwiftSourceCatalog.file(declaring: "Encodable"))
        transport.serve(file.remoteURL.absoluteString, text: "public protocol Encodable {}\npublic protocol Decodable {}")
        let store = SwiftSourceStore(directory: directory.url, transport: transport)
        let location = try await store.location(of: file)
        #expect(location.offset == 0 && location.kind == .source && location.version == "swift-6.2-RELEASE")

        transport.goOffline()
        let sibling = try #require(SwiftSourceCatalog.file(declaring: "Decodable"))
        #expect(try await store.location(of: sibling).offset == 29)
        #expect(transport.requests.count == 1)
    }

    @Test("Never saves a response that does not hold the declaration")
    func rejectsErrorPages() async throws {
        let directory = try TemporaryDirectory()
        let transport = FakeTransport()
        let file = try #require(SwiftSourceCatalog.file(declaring: "Bool"))
        transport.serve(file.remoteURL.absoluteString, text: "<html>Rate limited</html>")
        let store = SwiftSourceStore(directory: directory.url, transport: transport)
        await #expect(throws: SwiftSourceStore.Unavailable.self) { try await store.location(of: file) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.url.path).isEmpty)
    }

    @Test("Links to Apple's documentation for each imported framework")
    func appleDocumentation() {
        let fallback = AppleDocumentation.fallback(for: "View", imports: ["SwiftUI", "Foundation", "CustomLocalModule"])
        #expect(fallback.reason.contains("SwiftUI") && fallback.reason.contains("proprietary"))
        #expect(fallback.links.map(\.url.absoluteString) == [
            "https://developer.apple.com/documentation/foundation/view",
            "https://developer.apple.com/documentation/swiftui/view",
            "https://developer.apple.com/search/?q=View",
        ])
        #expect(!AppleDocumentation.covers(["CustomLocalModule"]))
    }
}
