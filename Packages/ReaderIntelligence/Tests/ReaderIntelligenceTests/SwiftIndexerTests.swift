import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("SwiftIndexer")
struct SwiftIndexerTests {
    @Test("Indexes types, protocols, extensions, actors, macros, doc comments, and conformances")
    func indexesSwiftDeclarations() async {
        let source = """
        import SwiftUI

        /// Loads user records.
        protocol UserStore {
            func find(id: Int) async -> String
        }

        /// Thread-safe store.
        actor RemoteUserStore: UserStore {
            func find(id: Int) async -> String {
                return ""
            }
        }

        @freestanding(expression)
        macro Tag(_ text: String) = #externalMacro(module: "Tags", type: "TagMacro")

        struct ProfileView: View {
            var body: some View {
                let name = #Tag("beta")
                return Image("ProfilePlaceholder")
            }
        }
        """

        let (snapshot, calls) = SwiftIndexer.index(source: source, path: "Sources/Profile.swift", contentHash: "h1")
        #expect(snapshot.imports == ["SwiftUI"])

        let store = snapshot.declarations.first { $0.name == "RemoteUserStore" }
        #expect(store?.kind == .actor)
        #expect(store?.conformances == ["UserStore"])
        #expect(store?.documentation == "Thread-safe store.")

        let macroDecl = snapshot.declarations.first { $0.name == "Tag" }
        #expect(macroDecl?.kind == .macro)
        #expect(snapshot.references.contains { $0.name == "Tag" && $0.kind == .macroUse })

        let imageCall = calls.first { $0.callName == "Image" }
        #expect(imageCall?.literalValue == "ProfilePlaceholder")

        let index = WorkspaceIndex()
        await index.upsert(snapshot)
        if case .resolved(let macroTarget) = await index.resolveDefinition(symbolName: "Tag") {
            #expect(macroTarget.symbolKind == .macro)
        } else {
            Issue.record("Expected macro use to resolve to its declaration")
        }
    }

    @Test("Distinguishes literal vs computed framework calls")
    func distinguishesLiteralAndComputedCalls() {
        let source = """
        func render(_ iconName: String) {
            _ = Image("StaticIcon")
            _ = Image(iconName)
            _ = UIImage(named: "LegacyIcon")
        }
        """
        let (_, calls) = SwiftIndexer.index(source: source, path: "Icons.swift", contentHash: "h2")
        let staticCall = calls.first { $0.callName == "Image" && $0.literalValue != nil }
        let dynamicCall = calls.first { $0.callName == "Image" && $0.literalValue == nil }
        let uiImageCall = calls.first { $0.callName == "UIImage" }

        #expect(staticCall?.literalValue == "StaticIcon")
        #expect(dynamicCall != nil)
        #expect(uiImageCall?.argumentLabel == "named")
        #expect(uiImageCall?.literalValue == "LegacyIcon")
    }
}
