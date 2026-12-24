import Darwin
import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("Swift stack regressions")
struct StackRegressionTests {
    @Test func onlyMatchingRulesOwnDiagnostics() {
        let engine = FrameworkRuleEngine()
        #expect(engine.follow("String", literal: nil) == nil)
        let computed = engine.follow("Image", literal: nil)
        guard case .unresolved = computed else { Issue.record("Missing computed argument diagnostic"); return }
    }

    @Test func gitAndFilesUseOneFormatPolicy() {
        let registry = LanguageRegistry.builtIn
        for path in ["Package.swift", "App.xcodeproj/project.pbxproj", "views/dashboard.html", "Source.cs", "Localizable.stringsdict"] {
            #expect(registry.visibility(ofPath: path) == .shown)
            #expect(registry.exportVisibility(ofPath: path) == .shown)
        }
        for path in ["lib.dll", "A.xcassets/Logo.imageset/icon.PNG"] {
            #expect(registry.exportVisibility(ofPath: path) == .shown)
            #expect(registry.visibility(ofPath: path) == .hidden)
        }
        #expect(registry.exportVisibility(ofPath: "other/icon.png") == .hidden)
    }

    @Test func fullCacheRoundTrip() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let index = WorkspaceIndex()
        let provider = try #require(LanguageRegistry.builtIn.provider(for: .swift))
        let start = ContinuousClock.now
        for i in 0..<5_000 {
            let source = """
            import SwiftUI
            struct Row\(i): View {
                var body: some View { Image("Logo\(i)") }
            }
            """
            let snapshot = provider.index(source: source, path: "Row\(i).swift",
                                          contentHash: ContentHash.hex(of: source))
            await index.insert(snapshot)
        }
        let indexed = ContinuousClock.now
        try await index.save(to: url, workspaceKey: "large", revision: "1")
        let reopened = WorkspaceIndex()
        #expect(await reopened.load(from: url, workspaceKey: "large", revision: "1"))
        #expect(await reopened.fileCount == 5_000)
        #expect(await reopened.file(at: "Row0.swift")?.frameworkCalls.first?.literalValue == "Logo0")
        #expect(await reopened.symbols(matching: "Row4999").first?.name == "Row4999")
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print("BENCHMARK: 5000 files indexed in \(start.duration(to: indexed)), cache round trip \(indexed.duration(to: .now)), test process peak RSS \(usage.ru_maxrss) bytes")
    }

    @Test func providerDispatchAndWarmCache() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "index.json")
        let provider = try #require(LanguageRegistry.builtIn.provider(for: .swift))
        let source = #"import SwiftUI; struct Header { var icon = Image("Logo") }"#
        let snapshot = provider.index(source: source, path: "Header.swift", contentHash: "a")
        let index = WorkspaceIndex()
        await index.insert(snapshot)
        try await index.save(to: url, workspaceKey: "repo", revision: "a")
        let reopened = WorkspaceIndex()
        #expect(await reopened.load(from: url, workspaceKey: "repo", revision: "a"))
        let restored = await reopened.file(at: "Header.swift")
        #expect(restored?.frameworkCalls.first?.literalValue == "Logo")
        #expect(restored?.imports == ["SwiftUI"])
        #expect(restored?.declarations.first?.name == "Header")
    }

    @Test func repeatedEnclosingNamesAndConformanceLocations() async throws {
        let source = """
        struct A: P { func first() {} }
        extension A { func second() {} }
        """
        let snapshot = SwiftLanguageProvider().index(source: source, path: "A.swift", contentHash: "a")
        let index = WorkspaceIndex()
        await index.insert(snapshot)
        let outline = await index.outline(of: "A.swift")
        #expect(outline.map { $0.children.map { $0.declaration.name } } == [["first"], ["second"]])
        let references = snapshot.references.filter { $0.name == "P" }
        #expect(references.map(\.range.offset) == [(source as NSString).range(of: "P").location])
    }

    @Test func propertyNamesDoNotCreateCallEdges() async throws {
        let source = "struct Editor { var channel: String }; func run() { channel() }"
        let snapshot = SwiftLanguageProvider().index(source: source, path: "A.swift", contentHash: "a")
        let index = WorkspaceIndex()
        await index.insert(snapshot)
        let run = try #require(snapshot.declarations.first { $0.name == "run" })
        #expect(await index.callHierarchy(for: run).callees.isEmpty)
    }

    @Test func rulePackCannotOverrideBuiltInOrTreatLiteralAsGlob() throws {
        var engine = FrameworkRuleEngine()
        let pack = try #require(engine.packs.first)
        let data = try JSONEncoder().encode(pack)
        #expect(throws: FrameworkRuleValidationError.self) { try engine.importPack(from: data) }
        engine.removePack(id: pack.id)
        #expect(engine.packs.contains(pack))
        let files = ["Assets.xcassets/Icons/Logo.imageset/Contents.json"]
        let result = engine.follow("Image", literal: "Logo", files: files)
        guard case .resolved = result else { Issue.record("Nested asset missing"); return }
        let wildcard = engine.follow("Image", literal: "*", files: files)
        guard case .unresolved = wildcard else { Issue.record("Literal became a wildcard"); return }
    }

    @Test func assetImagesMustBeAdjacentRegularFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let set = root.appending(path: "Logo.imageset")
        try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
        let image = set.appending(path: "Logo.png")
        try Data().write(to: image)
        try FileManager.default.createSymbolicLink(at: set.appending(path: "link.png"), withDestinationURL: image)
        func asset(_ name: String) -> URL? {
            AppleProjectParsers.assetImageURL(named: name, beside: set.appending(path: "Contents.json"), root: root)
        }
        #expect(asset("Logo.png") != nil)
        #expect(asset("../Logo.imageset/Logo.png") == nil)
        #expect(asset("link.png") == nil)
    }
}
