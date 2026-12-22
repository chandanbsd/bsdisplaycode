import Darwin
import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("Swift stack regressions")
struct StackRegressionTests {
    @Test func onlyMatchingRulesOwnDiagnostics() {
        let engine = FrameworkRuleEngine()
        #expect(engine.resolveIfApplicable(callName: "String", argumentLabel: nil, literalValue: nil,
                                           language: .swift, workspaceFiles: []) == nil)
        let computed = engine.resolveIfApplicable(callName: "Image", argumentLabel: nil, literalValue: nil,
                                                   language: .swift, workspaceFiles: [])
        guard case .unresolved = computed else { Issue.record("Missing computed argument diagnostic"); return }
    }

    @Test func gitAndFilesUseOneFormatPolicy() {
        let registry = LanguageRegistry.builtIn
        for path in ["Package.swift", "App.xcodeproj/project.pbxproj", "views/dashboard.html", "Source.cs", "Localizable.stringsdict"] {
            #expect(registry.isReadableWorkspaceFile(relativePath: path))
            #expect(registry.shouldExport(relativePath: path))
        }
        for path in ["lib.dll", "A.xcassets/Logo.imageset/icon.PNG"] {
            #expect(registry.shouldExport(relativePath: path))
            #expect(!registry.isReadableWorkspaceFile(relativePath: path))
        }
        #expect(!registry.shouldExport(relativePath: "other/icon.png"))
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
                                          contentHash: WorkspaceIndex.contentHash(of: source))
            await index.upsert(snapshot)
        }
        let indexed = ContinuousClock.now
        try await index.save(to: url, workspaceKey: "large", revision: "1")
        let reopened = WorkspaceIndex()
        #expect(await reopened.load(from: url, expectedWorkspaceKey: "large", expectedRevision: "1"))
        #expect(await reopened.indexedFileCount == 5_000)
        #expect(await reopened.snapshot(for: "Row0.swift")?.frameworkCalls.first?.literalValue == "Logo0")
        #expect(await reopened.searchSymbols(query: "Row4999").first?.name == "Row4999")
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
        await index.upsert(snapshot)
        try await index.save(to: url, workspaceKey: "repo", revision: "a")
        let reopened = WorkspaceIndex()
        #expect(await reopened.load(from: url, expectedWorkspaceKey: "repo", expectedRevision: "a"))
        let restored = await reopened.snapshot(for: "Header.swift")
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
        await index.upsert(snapshot)
        let outline = await index.fileOutline(for: "A.swift")
        #expect(outline.map { $0.children.map { $0.declaration.name } } == [["first"], ["second"]])
        let references = await index.findReferences(named: "P")
        #expect(references.map(\.offset) == [(source as NSString).range(of: "P").location])
    }

    @Test func propertyNamesDoNotCreateCallEdges() async throws {
        let source = "struct Editor { var channel: String }; func run() { channel() }"
        let snapshot = SwiftLanguageProvider().index(source: source, path: "A.swift", contentHash: "a")
        let index = WorkspaceIndex()
        await index.upsert(snapshot)
        let run = try #require(snapshot.declarations.first { $0.name == "run" })
        #expect(await index.callHierarchy(for: run).callees.isEmpty)
    }

    @Test func rulePackCannotOverrideBuiltInOrTreatLiteralAsGlob() throws {
        var engine = FrameworkRuleEngine()
        let pack = try #require(engine.packs.first)
        let data = try JSONEncoder().encode(pack)
        #expect(throws: FrameworkRuleValidationError.self) { try engine.importPack(from: data) }
        let removed = engine.removePack(id: pack.id)
        #expect(!removed)
        let files = ["Assets.xcassets/Icons/Logo.imageset/Contents.json"]
        let result = engine.resolve(callName: "Image", literalValue: "Logo", language: .swift, workspaceFiles: files)
        guard case .resolved = result else { Issue.record("Nested asset missing"); return }
        let wildcard = engine.resolve(callName: "Image", literalValue: "*", language: .swift, workspaceFiles: files)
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

    @Test func upstreamGeneratedAndMissingDeclarations() {
        for name in ["Int", "UInt"] {
            #expect(SwiftExternalSources.upstreamSource(for: name)?.relativePath.hasSuffix("IntegerTypes.swift.gyb") == true)
            #expect(SwiftExternalSources.declarationOffset(of: name, in: "public struct ${Self}") == 0)
        }
        #expect(SwiftExternalSources.upstreamSource(for: "ClosedRange")?.relativePath.hasSuffix("/ClosedRange.swift") == true)
        #expect(SwiftExternalSources.declarationOffset(of: "Int", in: "/// struct Int") == nil)
        #expect(SwiftExternalSources.declarationOffset(of: "Other", in: "public struct OtherType") == nil)
    }
}
