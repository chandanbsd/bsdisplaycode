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

        let snapshot = SwiftIndexer.index(source: source, path: "Sources/Profile.swift", contentHash: "h1")
        #expect(snapshot.imports == ["SwiftUI"])

        let store = snapshot.declarations.first { $0.name == "RemoteUserStore" }
        #expect(store?.kind == .actor)
        #expect(store?.conformances == ["UserStore"])
        #expect(store?.documentation == "Thread-safe store.")

        let macroDecl = snapshot.declarations.first { $0.name == "Tag" }
        #expect(macroDecl?.kind == .macro)
        #expect(snapshot.references.contains { $0.name == "Tag" && $0.kind == .macroUse })

        let imageCall = snapshot.frameworkCalls.first { $0.callName == "Image" }
        #expect(imageCall?.literalValue == "ProfilePlaceholder")

        let index = WorkspaceIndex()
        await index.insert(snapshot)
        if case .resolved(let macroTarget) = await index.resolveName("Tag") {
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
        let snapshot = SwiftIndexer.index(source: source, path: "Icons.swift", contentHash: "h2")
        let staticCall = snapshot.frameworkCalls.first { $0.callName == "Image" && $0.literalValue != nil }
        let dynamicCall = snapshot.frameworkCalls.first { $0.callName == "Image" && $0.literalValue == nil }
        let uiImageCall = snapshot.frameworkCalls.first { $0.callName == "UIImage" }

        #expect(staticCall?.literalValue == "StaticIcon")
        #expect(dynamicCall != nil)
        #expect(uiImageCall?.argumentLabel == "named")
        #expect(uiImageCall?.literalValue == "LegacyIcon")
    }

    @Test("Reads an import of one symbol as its module, and tells functions from methods")
    func scopedImportsAndFunctions() {
        let source = "import struct Foundation.Date\nimport UIKit\nfunc run() {}\nstruct A { func go() {} }"
        let snapshot = SwiftIndexer.index(source: source, path: "A.swift", contentHash: "h")
        #expect(snapshot.imports == ["Foundation", "UIKit"])
        #expect(snapshot.declarations.map(\.name) == ["run", "A", "go"])
        #expect(snapshot.declarations.map(\.kind) == [.function, .struct, .method])
    }

    @Test("A type resolves to its declaration when extensions share its name")
    func typeWithExtensions() async {
        let index = WorkspaceIndex()
        for (path, source) in [("A.swift", "struct Order {}"), ("B.swift", "extension Order {}\nextension String {}")] {
            await index.insert(SwiftIndexer.index(source: source, path: path, contentHash: path))
        }
        guard case .resolved(let order) = await index.resolveName("Order") else { Issue.record("Order is declared once"); return }
        #expect(order.filePath == "A.swift")
        guard case .resolved(let string) = await index.resolveName("String") else { Issue.record("Only an extension"); return }
        #expect(string.symbolKind == .extension)
    }
}
