import Foundation
import Testing
@testable import ReaderIntelligence

struct JavaTests {
    let provider = JavaLanguageProvider()
    func snapshot(_ source: String, _ path: String = "App.java") -> FileIndexSnapshot {
        provider.index(source: source, path: path, contentHash: WorkspaceIndex.contentHash(of: source))
    }

    @Test func source() throws {
        let source = """
        // 🍎 class Fake {}
        package demo;
        /** Details */
        public record Order(String name) {
            String description() { return "class Ghost {}"; }
            @interface Tag {}
        }
        """
        let file = snapshot(source)
        #expect(LanguageRegistry.builtIn.shouldExport(relativePath: "src/App.JAVA"))
        #expect(file.declarations.map(\.name) == ["Order", "name", "description", "Tag"])
        #expect(file.declarations.first?.documentation == "Details")
        let span = try #require(provider.highlight(source: source, path: "").first { $0.kind == "method" })
        #expect((source as NSString).substring(with: NSRange(location: span.offset, length: span.length)) == "description")
        #expect(span.link == true)
    }

    @Test func resolution() async throws {
        let index = WorkspaceIndex()
        let api = snapshot("package api; public interface Store<T> { T get(); T get(int id); }", "Store.java")
        let app = snapshot("""
        package app;
        import api.Store;
        class App implements Store<String> {
            Store<String> store;
            public String get() { return store.get(1); }
            void show(String name) { render("home"); print(name); }
        }
        """)
        for file in [api, app, snapshot("package other; public class Store {}", "Other.java")] { await index.upsert(file) }
        let method = try #require(app.declarations.first { $0.name == "get" })
        let hierarchy = await index.callHierarchy(for: method)
        #expect(hierarchy.callees.map(\.id) == api.declarations.filter { $0.kind == .method }.suffix(1).map(\.id))
        let store = try #require(api.declarations.first)
        #expect(await index.typeHierarchy(for: store).subtypes.map(\.title) == ["App"])
        #expect(await index.findReferences(to: store).count == 3)
        #expect(app.frameworkCalls.first { $0.callName == "render" }?.literalValue == "home")
        let parameter = try #require(app.declarations.first { $0.name == "name" })
        #expect(await index.findReferences(to: parameter).count == 1)
    }

    @Test func ambiguity() async throws {
        let index = WorkspaceIndex()
        let app = snapshot("class A { void f(int x) {} void f(String s) {} void run() { f(x); missing(); } }")
        await index.upsert(app)
        let call = try #require(app.references.first { $0.name == "f" })
        guard case .ambiguous(let options, _) = await index.resolveDefinition(symbolName: "f", fromFile: app.filePath, offset: call.range.offset)
        else { Issue.record("Expected overloaded candidates"); return }
        #expect(options.count == 2)
        guard case .unresolved = await index.resolveDefinition(symbolName: "missing", fromFile: app.filePath)
        else { Issue.record("Unknown method resolved"); return }
    }
}
