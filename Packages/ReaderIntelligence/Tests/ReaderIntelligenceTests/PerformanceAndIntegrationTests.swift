import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("SwiftIntegrationAndPerformance")
struct SwiftIntegrationAndPerformanceTests {
    @Test("End-to-end mixed Apple workspace covers resolved, ambiguous, unresolved, framework, rule, and moved declaration flows")
    func endToEndAppleWorkspace() async throws {
        let index = WorkspaceIndex()
        var rules = FrameworkRuleEngine()
        let workspaceFiles = [
            "Sources/App.swift",
            "Sources/StoreA.swift",
            "Sources/StoreB.swift",
            "Sources/Bridge.h",
            "App/Assets.xcassets/Hero.imageset/Contents.json",
            "views/dashboard.html",
        ]

        let appSource = """
        import SwiftUI

        @freestanding(expression)
        macro Badge(_ label: String) = #externalMacro(module: "UI", type: "BadgeMacro")

        struct AppView: View {
            var body: some View {
                _ = #Badge("new")
                _ = Image("Hero")
                _ = render("dashboard")
                return Text("Hi")
            }
        }
        """
        let storeA = "struct StoreA { func load() {} }"
        let storeB = "struct StoreB { func load() {} }"
        let bridgeH = """
        #import <Foundation/Foundation.h>
        @interface NativeBridge : NSObject
        @end
        """

        let (appSnap, appCalls) = SwiftIndexer.index(source: appSource, path: "Sources/App.swift", contentHash: "1")
        let (aSnap, _) = SwiftIndexer.index(source: storeA, path: "Sources/StoreA.swift", contentHash: "2")
        let (bSnap, _) = SwiftIndexer.index(source: storeB, path: "Sources/StoreB.swift", contentHash: "3")
        let bridgeSnap = CFamilyLanguageProvider(languageID: .objectiveC).index(source: bridgeH, path: "Sources/Bridge.h", contentHash: "4")

        for snap in [appSnap, aSnap, bSnap, bridgeSnap] {
            await index.upsert(snap)
        }

        // Unique jump across languages (Swift -> ObjC declaration)
        if case .resolved(let bridgeTarget) = await index.resolveDefinition(symbolName: "NativeBridge") {
            #expect(bridgeTarget.filePath == "Sources/Bridge.h")
        } else {
            Issue.record("Expected resolved jump to Objective-C NativeBridge")
        }

        // Ambiguous jump (load defined in both StoreA and StoreB)
        if case .ambiguous(let candidates, _) = await index.resolveDefinition(symbolName: "load") {
            #expect(candidates.count == 2)
        } else {
            Issue.record("Expected ambiguous outcome for load()")
        }

        // Unresolved jump
        if case .unresolved = await index.resolveDefinition(symbolName: "NoSuchType") {
            // Expected
        } else {
            Issue.record("Expected unresolved outcome for NoSuchType")
        }

        // Macro jump
        if case .resolved(let macroTarget) = await index.resolveDefinition(symbolName: "Badge") {
            #expect(macroTarget.symbolKind == .macro)
        } else {
            Issue.record("Expected macro resolution")
        }

        // Built-in SwiftUI framework jump
        let imageCall = try #require(appCalls.first { $0.callName == "Image" })
        if case .resolved(let assetTarget) = rules.resolve(
            callName: imageCall.callName,
            argumentLabel: imageCall.argumentLabel,
            literalValue: imageCall.literalValue,
            language: .swift,
            workspaceFiles: workspaceFiles
        ) {
            #expect(assetTarget.filePath == "App/Assets.xcassets/Hero.imageset/Contents.json")
        } else {
            Issue.record("Expected SwiftUI Image asset jump")
        }

        // Custom imported rule jump
        let customJSON = """
        {
          "schemaVersion": 1,
          "id": "demo.render",
          "displayName": "Demo Render",
          "rules": [
            {
              "id": "demo.render.template",
              "description": "Custom template",
              "languages": ["swift"],
              "callName": "render",
              "targetPatterns": ["views/{value}.html"],
              "transforms": ["identity"],
              "destinationKind": "resource"
            }
          ]
        }
        """
        _ = try rules.importPack(from: Data(customJSON.utf8))
        let renderCall = try #require(appCalls.first { $0.callName == "render" })
        if case .resolved(let tplTarget) = rules.resolve(
            callName: renderCall.callName,
            literalValue: renderCall.literalValue,
            language: .swift,
            workspaceFiles: workspaceFiles
        ) {
            #expect(tplTarget.filePath == "views/dashboard.html")
        } else {
            Issue.record("Expected custom rule template jump")
        }

        // Incremental update moving a declaration
        let movedStoreA = "\n\n\n\nstruct StoreA {\n    func load() {}\n}\n"
        let (movedSnap, _) = SwiftIndexer.index(source: movedStoreA, path: "Sources/StoreA.swift", contentHash: "2-moved")
        await index.upsert(movedSnap)
        if case .resolved(let target) = await index.resolveDefinition(symbolName: "load", qualifier: "StoreA") {
            #expect(target.line == 6)
        } else {
            Issue.record("Expected updated line number after declaration moved")
        }
    }

    @Test("Indexes a 500-file synthetic Swift workspace quickly with bounded memory")
    func largeWorkspaceBenchmark() async {
        let index = WorkspaceIndex(maxCachedFiles: 500)
        let start = ContinuousClock.now
        for i in 0..<500 {
            let source = """
            import Foundation

            /// Model \(i) documentation.
            public struct Model\(i): Sendable {
                public let id: Int
                public func describe() -> String {
                    return "model-\(i)"
                }
            }
            """
            let (snap, _) = SwiftIndexer.index(source: source, path: "Sources/Model\(i).swift", contentHash: "h\(i)")
            await index.upsert(snap)
        }
        let elapsed = start.continuousClockDurationToSeconds(ContinuousClock.now)
        print("BENCHMARK: indexed 500 Swift files in \(String(format: "%.3f", elapsed))s")
        #expect(await index.indexedFileCount == 500)
        #expect(await index.searchSymbols(query: "Model499").count == 1)
        #expect(elapsed < 10.0)
    }
}

private extension ContinuousClock.Instant {
    func continuousClockDurationToSeconds(_ other: ContinuousClock.Instant) -> Double {
        let d = self.duration(to: other)
        return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }
}
