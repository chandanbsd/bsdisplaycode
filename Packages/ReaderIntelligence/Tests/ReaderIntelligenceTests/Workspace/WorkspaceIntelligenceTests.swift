import Foundation
import Testing
@testable import ReaderIntelligence

/// A workspace held in memory, whose files can be edited between two indexing runs.
private final class FakeWorkspace: WorkspaceContents, @unchecked Sendable {
    let identity: WorkspaceIdentity
    private let lock = NSLock()
    private var files: [String: String]
    private var read: [String] = []

    init(_ files: [String: String], revision: String? = nil) {
        self.files = files
        identity = WorkspaceIdentity(key: "test", revision: revision)
    }

    var paths: [String] { lock.withLock { files.keys.sorted() } }
    var readPaths: [String] { lock.withLock { read } }

    func set(_ text: String?, at path: String) { lock.withLock { files[path] = text } }

    func text(at path: String) throws -> String {
        try lock.withLock {
            read.append(path)
            guard let text = files[path] else { throw CocoaError(.fileReadNoSuchFile) }
            return text
        }
    }

    func size(of path: String) -> Int? { lock.withLock { files[path]?.utf8.count } }
}

@Suite("WorkspaceIntelligence")
struct WorkspaceIntelligenceTests {
    private let directory: TemporaryDirectory
    private let transport = FakeTransport()
    private let rules: FrameworkRuleStore

    init() throws {
        directory = try TemporaryDirectory()
        rules = FrameworkRuleStore(directory: directory.url.appending(path: "Rules"))
    }

    private func intelligence(_ contents: any WorkspaceContents) -> WorkspaceIntelligence {
        func folder(_ name: String) -> URL { directory.url.appending(path: name) }
        return WorkspaceIntelligence(
            contents: contents, rules: rules,
            libraries: LibrarySources(
                java: JavaSourceStore(directory: folder("Java"), transport: transport),
                python: PythonSourceStore(directory: folder("Python"), transport: transport),
                swift: SwiftSourceStore(directory: folder("Swift"), transport: transport)
            ),
            indexDirectory: folder("Indexes")
        )
    }

    private func offset(of text: String, in source: String) -> Int {
        (source as NSString).range(of: text).location
    }

    @Test("Reads every ecosystem of a mixed repository into one overview")
    func overview() async throws {
        let workspace = FakeWorkspace([
            "Package.swift": #"let package = Package(name: "Tool", targets: [.target(name: "Core")])"#,
            "Sources/App.swift": "import SwiftUI\nstruct App {}",
            "Podfile": "target 'App' do\n  pod 'Kit', '1.2'\nend",
            "service/pyproject.toml": "[project]\nname = \"service\"",
            "service/.python-version": "3.12\n",
            "backend/pom.xml": "<project><artifactId>backend</artifactId></project>",
            "backend/src/Main.java": """
            import org.springframework.stereotype.Service;
            @Entity @Table(name="orders") public class Main { public static void main(String[] args) {} }
            """,
            "backend/schema.sql": "CREATE TABLE orders (id INT);",
        ])
        let overview = try #require(await intelligence(workspace).prepare())
        #expect(overview.apple.swiftPackages.map(\.name) == ["Tool"])
        #expect(overview.apple.cocoaPods.map(\.name) == ["Kit"])
        #expect(overview.python.projects.map(\.name) == ["service"])
        #expect(overview.python.statedPythonVersion(forFile: "service/app.py") == "3.12")
        #expect(overview.java.projects.map(\.name) == ["backend"])
        #expect(overview.java.frameworks == ["Spring"])
        #expect(overview.java.entryPoints.map(\.filePath) == ["backend/src/Main.java"])
        #expect(overview.java.relationships.first?.candidates.map(\.filePath) == ["backend/schema.sql"])
        #expect(overview.frameworks.map(\.id) == ["apple.swiftui"])
        #expect(overview.unindexedFileCount == 0)
    }

    @Test("Reuses a saved index of a revision without reading its sources again")
    func immutableRevision() async throws {
        let files = ["A.swift": "struct First {}", "B.swift": "struct Second {}"]
        _ = await intelligence(FakeWorkspace(files, revision: "abc")).prepare()

        let reopened = FakeWorkspace(files, revision: "abc")
        let intelligence = intelligence(reopened)
        #expect(await intelligence.symbols(matching: "First").isEmpty)
        _ = await intelligence.prepare()
        #expect(await intelligence.symbols(matching: "First").map(\.filePath) == ["A.swift"])
        #expect(reopened.readPaths.isEmpty)
    }

    @Test("Notices files of a folder that were edited, added and removed")
    func changedFolder() async throws {
        let workspace = FakeWorkspace(["A.swift": "struct Old {}", "B.swift": "struct Gone {}"])
        _ = await intelligence(workspace).prepare()
        workspace.set("struct New {}", at: "A.swift")
        workspace.set(nil, at: "B.swift")
        workspace.set("struct Added {}", at: "C.swift")

        let reopened = intelligence(workspace)
        _ = await reopened.prepare()
        for name in ["Old", "Gone"] { #expect(await reopened.symbols(matching: name).isEmpty) }
        for name in ["New", "Added"] { #expect(await reopened.symbols(matching: name).count == 1) }
    }

    @Test("Answers wait for indexing that has started")
    func questionsWait() async throws {
        let sources = Dictionary(uniqueKeysWithValues: (0..<200).map { ("F\($0).swift", "struct Type\($0) {}") })
        let intelligence = intelligence(FakeWorkspace(sources))
        let preparation = Task { await intelligence.prepare() }
        while await intelligence.symbols(matching: "Type199").isEmpty { await Task.yield() }
        #expect(await preparation.value != nil)
    }

    @Test("A framework rule outranks symbol lookup, and an imported one applies at once")
    func frameworkRules() async throws {
        let source = #"func show() { Image("Logo"); render("home") }"#
        let workspace = FakeWorkspace([
            "App.swift": source, "Assets.xcassets/Logo.imageset/Contents.json": "{}", "views/home.html": "<p>",
        ])
        let intelligence = intelligence(workspace)
        _ = await intelligence.prepare()
        guard case .source(let asset) = await intelligence.destination(at: offset(of: "Image", in: source), in: "App.swift")
        else { Issue.record("The asset was not found"); return }
        #expect(asset.filePath == "Assets.xcassets/Logo.imageset/Contents.json")

        let call = offset(of: "render", in: source)
        guard case .unavailable = await intelligence.destination(at: call, in: "App.swift")
        else { Issue.record("No rule covers render yet"); return }
        let pack = FrameworkRulePack(id: "team", displayName: "Team", rules: [FrameworkConventionRule(
            id: "render", description: "Template", languages: [.swift], callName: "render", targetPatterns: ["views/{value}.html"]
        )])
        try await rules.importPack(from: JSONEncoder().encode(pack))
        guard case .source(let template) = await intelligence.destination(at: call, in: "App.swift")
        else { Issue.record("The imported rule was not used"); return }
        #expect(template.filePath == "views/home.html")
        #expect(await intelligence.frameworks().map(\.id) == ["team"])

        // Another store on the same folder, as in the next launch, still has it until it is removed.
        let next = FrameworkRuleStore(directory: directory.url.appending(path: "Rules"))
        #expect(await next.packs.contains { $0.id == "team" && $0.origin == .userImported })
        try await next.removePack(id: "team")
        let last = FrameworkRuleStore(directory: directory.url.appending(path: "Rules"))
        #expect(await !last.packs.contains { $0.id == "team" })
    }

    @Test("Finds a route by its path and follows an entry point to its function")
    func pythonRoutesAndEntryPoints() async throws {
        let source = "from flask import Flask\napp = Flask(__name__)\n\n@app.route(\"/orders\")\ndef orders():\n    pass\n"
        let intelligence = intelligence(FakeWorkspace(["shop/web.py": source]))
        _ = await intelligence.prepare()
        #expect(await intelligence.symbols(matching: "/orders").map(\.qualifiedName) == ["ROUTE /orders"])
        let entry = PythonEntryPoint(name: "shop", target: "shop.web:orders", kind: "console")
        guard case .source(let target) = await intelligence.destination(of: entry, inManifest: "pyproject.toml")
        else { Issue.record("The entry point was not found"); return }
        #expect(target.filePath == "shop/web.py" && target.line == 5)
    }

    @Test("Opens open-source Swift declarations, and Apple's documentation when they cannot be fetched")
    func swiftLibraries() async throws {
        let source = "import SwiftUI\nlet a: Bool = true\nlet b: Array = []\nlet c: Scene? = nil\nlet d = missing"
        let intelligence = intelligence(FakeWorkspace(["App.swift": source]))
        _ = await intelligence.prepare()
        func follow(_ name: String) async -> Destination {
            await intelligence.destination(at: offset(of: name, in: source), in: "App.swift")
        }
        let file = try #require(SwiftSourceCatalog.file(declaring: "Bool"))
        transport.serve(file.remoteURL.absoluteString, text: "public struct Bool {}")
        guard case .library(let location) = await follow("Bool") else { Issue.record("Bool has source"); return }
        #expect(location.packageName == "Swift")
        guard case .documentation(let array) = await follow("Array") else { Issue.record("Array has a fallback"); return }
        #expect(array.reason.contains("could not be downloaded"))
        guard case .documentation(let scene) = await follow("Scene") else { Issue.record("Scene is Apple's"); return }
        #expect(scene.reason.contains("proprietary"))
    }

    @Test("Downloads a Java library, then navigates into it and keeps it apart from the workspace")
    func javaLibraries() async throws {
        let source = "import demo.Greeter;\nclass App { Greeter greeter; }"
        let workspace = FakeWorkspace([
            "build.gradle": "implementation 'org.demo:greeter:1.0'", "src/main/java/App.java": source,
        ], revision: "1")
        let intelligence = intelligence(workspace)
        let before = try #require(await intelligence.prepare())
        let release = try #require(before.java.projects.first?.dependencies.first?.release)
        #expect(before.java.savedReleases.isEmpty)

        transport.serve(release.sourceURL.absoluteString, Self.storedZip([
            ("demo/Greeter.java", "package demo; public class Greeter { public static void main(String[] a) {} }"),
            ("../escape.java", "class Escape {}"), ("META-INF/MANIFEST.MF", "x"),
        ]))
        let after = try #require(try await intelligence.downloadJavaSources(release))
        #expect(after.java.savedReleases == [release])
        #expect(after.java.libraryFiles.values.allSatisfy { $0 == release } && after.java.libraryFiles.count == 1)
        #expect(after.java.entryPoints.isEmpty)
        guard case .source(let target) = await intelligence.destination(
            at: offset(of: "Greeter greeter", in: source), in: "src/main/java/App.java"
        ) else { Issue.record("The library class was not found"); return }
        #expect(target.filePath.hasSuffix("/demo/Greeter.java") && target.destinationKind == .dependencySource)
        #expect(after.java.libraryFiles[target.filePath] == release)
    }

    @Test("Reports a Java release that Maven Central does not have, and saves nothing")
    func missingJavaRelease() async throws {
        let store = JavaSourceStore(directory: directory.url.appending(path: "Java"), transport: transport)
        let release = try #require(JavaRelease(module: "org.demo:none", version: "9"))
        await #expect(throws: JavaSourceStore.Failure.self) { try await store.download(release) }
        #expect(!store.isSaved(release))
        transport.serve(release.sourceURL.absoluteString, Self.storedZip([("README.md", "no sources")]))
        await #expect(throws: JavaSourceStore.Failure.self) { try await store.download(release) }
        #expect(!store.isSaved(release))
    }

    /// A ZIP archive of uncompressed files.
    static func storedZip(_ files: [(path: String, text: String)]) -> Data {
        func bytes(_ value: Int, _ count: Int) -> [UInt8] { (0..<count).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        var body: [UInt8] = []
        var directory: [UInt8] = []
        for (path, text) in files {
            let name = Array(path.utf8), data = Array(text.utf8)
            let sizes = bytes(0, 4) + bytes(data.count, 4) + bytes(data.count, 4) + bytes(name.count, 2) + bytes(0, 2)
            directory += bytes(0x0201_4B50, 4) + bytes(20, 2) + bytes(20, 2) + bytes(0, 8) + sizes + bytes(0, 10)
                + bytes(body.count, 4) + name
            body += bytes(0x0403_4B50, 4) + bytes(20, 2) + bytes(0, 8) + sizes + name + data
        }
        let end = bytes(0x0605_4B50, 4) + bytes(0, 4) + bytes(files.count, 2) + bytes(files.count, 2)
            + bytes(directory.count, 4) + bytes(body.count, 4) + bytes(0, 2)
        return Data(body + directory + end)
    }
}
