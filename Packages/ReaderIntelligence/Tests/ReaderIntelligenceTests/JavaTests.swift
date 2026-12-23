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

extension JavaTests {
    @Test func manifests() throws {
        let projects = JavaProject.parse([
            "pom.xml": """
            <project><artifactId>sample</artifactId><modules><module>api</module></modules>
            <properties><v>1.2</v></properties><dependencyManagement><dependencies>
            <dependency><groupId>org.demo</groupId><artifactId>lib</artifactId><version>${v}</version></dependency>
            </dependencies></dependencyManagement><dependencies><dependency><groupId>org.demo</groupId>
            <artifactId>lib</artifactId></dependency></dependencies></project>
            """,
            "build.gradle.kts": "implementation(libs.demo.core)\nimplementation(project(\":shared\"))",
            "gradle/libs.versions.toml": "v = \"2\"\ndemo-core = { module = \"org.demo:core\", version.ref = \"v\" }",
            "gradle.lockfile": "org.demo:core:2.1=runtimeClasspath",
        ])
        let maven = try #require(projects.first { $0.name == "sample" })
        #expect(maven.modules == ["api"])
        #expect(maven.dependencies.last?.sourceURL?.absoluteString == "https://repo.maven.apache.org/maven2/org/demo/lib/1.2/lib-1.2-sources.jar")
        let gradle = try #require(projects.first { $0.id == "build.gradle.kts" })
        #expect(gradle.dependencies.first?.version == "2.1")
        #expect(gradle.modules == ["shared"])
        #expect(JavaDependency(module: "bad:../lib", version: "1", configuration: "").sourceURL == nil)
        #expect(JavaDependency(module: "org.demo:lib", version: "1.+", configuration: "").sourceURL == nil)
        #expect(JavaProject.parse(["pom.xml": "<!DOCTYPE x><project/>"]).first?.dependencies.isEmpty == true)
    }
}

extension JavaTests {
    @Test func offlineUpdate() async throws {
        let index = WorkspaceIndex()
        let first = snapshot("class A {}")
        await index.upsert(first)
        let cache = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        try await index.save(to: cache, workspaceKey: "demo", revision: "1")
        let reopened = WorkspaceIndex()
        #expect(await reopened.load(from: cache, expectedWorkspaceKey: "demo", expectedRevision: "1"))
        #expect(await reopened.snapshot(for: "App.java") == first)
        await reopened.upsert(snapshot("\nclass A {}"))
        #expect(await reopened.searchSymbols(query: "A").map(\.range.line) == [2])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["JAVA_READER_FIXTURE"] != nil))
    func realWorkspace() async throws {
        let root = URL(filePath: try #require(ProcessInfo.processInfo.environment["JAVA_READER_FIXTURE"]))
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        let files = enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "java" }
        let index = WorkspaceIndex()
        let started = Date()
        var maxRead: TimeInterval = 0
        for (i, file) in files.enumerated() {
            let source = try String(contentsOf: file, encoding: .utf8)
            await index.upsert(snapshot(source, String(file.path.dropFirst(root.path.count + 1))))
            if i.isMultiple(of: 100) {
                let read = Date()
                _ = provider.highlight(source: source, path: file.path)
                maxRead = max(maxRead, Date().timeIntervalSince(read))
            }
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        print("Java files \(files.count), elapsed \(Date().timeIntervalSince(started)), peak RSS \(usage.ru_maxrss), max sampled highlight \(maxRead)")
        #expect(await index.indexedFileCount == files.count)
        #expect(!files.isEmpty)
        if files.contains(where: { $0.lastPathComponent == "OwnerController.java" }) {
            let links = await index.javaRelationships(schemas: [:])
            #expect(links.contains { $0.label == "GET /owners/new" })
            #expect(links.contains { $0.label == "Table owners" })
        }
    }
}

extension JavaTests {
    @Test func frameworks() {
        let file = snapshot("""
        @RequestMapping("/api") class Users {
            @GetMapping(path="/users") public void users() {}
            @Autowired @Qualifier("db") Store store;
        }
        @Service("db") class Database implements Store {}
        @Service("test") class Mock implements Store {}
        @Path("orders") class Orders { @GET @Path("{id}") public void get() {} }
        @Entity @Table(name="orders") class Order {
            @Column(name="ref") String code;
            @OneToMany(mappedBy="order") List<Item> items;
        }
        @Entity class Item { @ManyToOne Order order; }
        """)
        let links = JavaFrameworks.relationships([file], schemas: ["schema.sql": "CREATE TABLE orders (ref VARCHAR);"])
        #expect(links.first { $0.label == "Table orders" }?.candidates.first?.filePath == "schema.sql")
        #expect(links.contains { $0.label == "GET /api/users" && $0.origin.title == "users" })
        #expect(links.contains { $0.label == "GET /orders/{id}" })
        #expect(links.contains { $0.label == "Table orders" })
        #expect(links.contains { $0.label == "Column ref" })
        #expect(links.first { $0.label.hasPrefix("Inject") }?.candidates.map(\.title) == ["Database"])
        #expect(links.first { $0.label.hasPrefix("OneToMany") }?.candidates.map(\.title) == ["Item", "order"])
    }

    @Test func importedRule() throws {
        var engine = FrameworkRuleEngine()
        let pack = FrameworkRulePack(id: "test.java", displayName: "Java templates", origin: .userImported,
            rules: [FrameworkConventionRule(id: "render", description: "Template", languages: [.java],
                callName: "render", targetPatterns: ["templates/{value}.html"])])
        _ = try engine.importPack(from: JSONEncoder().encode(pack), origin: .userImported)
        let file = snapshot(#"class A { void run() { render("home"); render("x" + name); } }"#)
        let calls = file.frameworkCalls
        func outcome(_ call: FrameworkCallSite) -> NavigationOutcome? {
            engine.resolveIfApplicable(callName: call.callName, argumentLabel: nil, literalValue: call.literalValue,
                language: .java, workspaceFiles: ["templates/home.html"])
        }
        let first = try #require(calls.first)
        guard case .resolved = outcome(first), case .unresolved = outcome(try #require(calls.last)) else {
            Issue.record("Literal and computed arguments should differ"); return
        }
        engine.removePack(id: pack.id)
        #expect(outcome(first) == nil)
    }
}

extension JavaTests {
    @Test func dependencyContext() async throws {
        let builds = JavaProject.parse([
            "app/build.gradle": "implementation 'org.example:lib:1.0'",
            "other/build.gradle": "implementation 'org.example:lib:2.0'"
        ])
        let index = WorkspaceIndex()
        var folders: [String: String] = [:]
        for project in builds {
            let dependency = try #require(project.dependencies.first)
            let folder = "/offline/" + (try #require(dependency.version))
            folders[try #require(dependency.sourceURL?.absoluteString)] = folder
            await index.upsert(snapshot("package library; public class Api {}", folder + "/Api.java"))
        }
        await index.setJavaProjects(builds, sources: folders)
        let app = snapshot("import library.Api; class App { Api api; }", "app/src/main/java/App.java")
        await index.upsert(app)
        let ref = try #require(app.references.last { $0.name == "Api" })
        guard case .resolved(let target) = await index.resolveDefinition(symbolName: "Api", fromFile: app.filePath, offset: ref.range.offset)
        else { Issue.record("Expected only the declared version"); return }
        #expect(target.filePath == "/offline/1.0/Api.java")
        #expect(target.destinationKind == .dependencySource)
    }

    @Test func jdkVersion() {
        let project = JavaProject.parse(["build.gradle": "languageVersion = JavaLanguageVersion.of(17)"])
        #expect(JavaProject.jdkDocumentation(symbol: "String", imports: [], projects: project)?
            .documentationLinks.first?.url.absoluteString.contains("/17/") == true)
        #expect(JavaProject.jdkDocumentation(symbol: "String", imports: [], projects: [])?.documentationLinks.isEmpty == true)
    }
}

extension JavaTests {
    @Test func localParentAndTestScope() throws {
        let projects = JavaProject.parse([
            "pom.xml": """
            <project><groupId>sample</groupId><artifactId>parent</artifactId><version>1</version>
            <dependencyManagement><dependencies><dependency><groupId>sample</groupId>
            <artifactId>lib</artifactId><version>2</version></dependency></dependencies></dependencyManagement></project>
            """,
            "app/pom.xml": """
            <project><parent><groupId>sample</groupId><artifactId>parent</artifactId><version>1</version></parent>
            <artifactId>app</artifactId><dependencies><dependency><groupId>sample</groupId><artifactId>lib</artifactId>
            <scope>test</scope></dependency></dependencies></project>
            """,
            "lib/pom.xml": "<project><groupId>sample</groupId><artifactId>lib</artifactId><version>2</version></project>",
            "old/pom.xml": "<project><groupId>sample</groupId><artifactId>lib</artifactId><version>1</version></project>"
        ])
        #expect(projects.first { $0.name == "app" }?.dependencies.first?.version == "2")
        let context = JavaVisibility(projects, sources: [:])
        #expect(context.allows("lib/A.java", from: "app/src/test/App.java"))
        #expect(!context.allows("old/A.java", from: "app/src/test/App.java"))
        #expect(!context.allows("lib/A.java", from: "app/src/main/App.java"))
    }
}
