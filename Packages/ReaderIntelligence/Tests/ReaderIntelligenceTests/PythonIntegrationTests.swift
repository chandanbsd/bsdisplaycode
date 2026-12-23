import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("PythonIntegrationAndPerformance")
struct PythonIntegrationTests {
    private let python = PythonLanguageProvider()

    private func peakMemory() -> Int {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Int(usage.ru_maxrss)
    }

    @Test("A mixed Swift, Objective-C, C and Python workspace keeps each language's navigation")
    func mixedWorkspace() async throws {
        let index = WorkspaceIndex()
        let (swiftSnapshot, _) = SwiftIndexer.index(
            source: "struct Greeter { func hello() {} }\nfunc run() { Greeter().hello() }\n",
            path: "Sources/Greeter.swift", contentHash: "1"
        )
        let objC = CFamilyLanguageProvider(languageID: .objectiveC).index(
            source: "@interface Bridge : NSObject\n@end\n", path: "Sources/Bridge.h", contentHash: "2"
        )
        let c = CFamilyLanguageProvider(languageID: .c).index(source: "int add(int a, int b) { return a + b; }\n", path: "native/add.c", contentHash: "3")
        let helper = python.index(source: "def hello():\n    return 1\n", path: "tools/helper.py", contentHash: "4")
        let script = python.index(
            source: "from helper import hello\nimport os\n\nhello()\nos.getcwd()\n", path: "tools/script.py", contentHash: "5"
        )
        for snapshot in [swiftSnapshot, objC, c, helper, script] { await index.upsert(snapshot) }

        // Python: import-aware. `hello` in the script is the Python function, not the Swift method of the same name.
        let source = "from helper import hello\nimport os\n\nhello()\nos.getcwd()\n"
        let call = (source as NSString).range(of: "hello()").location
        guard case .resolved(let pythonTarget)? = (await index.resolveReference(at: call, in: "tools/script.py"))?.outcome else {
            Issue.record("Python call not resolved")
            return
        }
        #expect(pythonTarget.filePath == "tools/helper.py")

        // Swift: the name-based resolver still reports the two declarations named `hello`.
        if case .ambiguous(let targets, _) = await index.resolveDefinition(symbolName: "hello") {
            #expect(Set(targets.map(\.filePath)) == ["Sources/Greeter.swift", "tools/helper.py"])
        } else {
            Issue.record("Swift name lookup should still see both declarations")
        }
        // Other languages' declarations are found, and Python outlines and symbol search coexist with them.
        if case .resolved(let bridge) = await index.resolveDefinition(symbolName: "Bridge") { #expect(bridge.filePath == "Sources/Bridge.h") }
        else { Issue.record("Objective-C jump lost") }
        if case .resolved(let add) = await index.resolveDefinition(symbolName: "add") { #expect(add.filePath == "native/add.c") }
        else { Issue.record("C jump lost") }
        #expect(await index.searchSymbols(query: "hello").map(\.language).contains(.python))
        #expect(await index.fileOutline(for: "tools/helper.py").map(\.declaration.name) == ["hello"])

        // A Swift declaration's references still come from the name-based search, a Python one's from resolution.
        let swiftHello = try #require(await index.searchSymbols(query: "hello").first { $0.language == .swift })
        #expect(await index.findReferences(to: swiftHello).isEmpty == false)
        let pythonHello = try #require(await index.searchSymbols(query: "hello").first { $0.language == .python })
        // The import and the call are both references to it, and nothing in Swift is.
        let pythonReferences = await index.findReferences(to: pythonHello)
        #expect(pythonReferences.map(\.line) == [1, 4])
        #expect(pythonReferences.allSatisfy { $0.filePath == "tools/script.py" })
    }

    @Test("An edit that moves a declaration is followed, and a stale or changed revision is never read")
    func movedDeclarationAndPersistence() async throws {
        let index = WorkspaceIndex()
        await index.upsert(python.index(source: "def target(): ...\n", path: "lib.py", contentHash: "v1"))
        let source = "from lib import target\ntarget()\n"
        await index.upsert(python.index(source: source, path: "use.py", contentHash: "u1"))
        let call = (source as NSString).range(of: "target()").location

        guard case .resolved(let before)? = (await index.resolveReference(at: call, in: "use.py"))?.outcome else { Issue.record("not resolved"); return }
        #expect(before.line == 1)

        // The declaration moves down: the next resolution lands on the new line without reindexing the caller.
        await index.upsert(python.index(source: "# header\n# header\n\ndef target(): ...\n", path: "lib.py", contentHash: "v2"))
        guard case .resolved(let after)? = (await index.resolveReference(at: call, in: "use.py"))?.outcome else { Issue.record("not resolved"); return }
        #expect(after.line == 4 && after.offset > before.offset)

        // Persisted facts, call sites and hints survive a relaunch. A different revision is refused.
        let url = FileManager.default.temporaryDirectory.appending(path: "python-index-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try await index.save(to: url, workspaceKey: "w", revision: "r1")
        let restored = WorkspaceIndex()
        #expect(await restored.load(from: url, expectedWorkspaceKey: "w", expectedRevision: "r2") == false)
        #expect(await restored.indexedFileCount == 0)
        #expect(await restored.load(from: url, expectedWorkspaceKey: "w", expectedRevision: "r1"))
        guard case .resolved(let reloaded)? = (await restored.resolveReference(at: call, in: "use.py"))?.outcome else { Issue.record("not resolved after reload"); return }
        #expect(reloaded.line == 4)
        #expect(await restored.snapshot(for: "use.py") == (await index.snapshot(for: "use.py")))

        // An unreadable file leaves nothing half loaded.
        try Data("not an index".utf8).write(to: url)
        let untouched = WorkspaceIndex()
        #expect(await untouched.load(from: url, expectedWorkspaceKey: "w", expectedRevision: "r1") == false)
    }

    @Test("Indexes thousands of files quickly, with bounded memory and a compact, reloadable cache")
    func scale() async throws {
        let fileCount = 2_000
        let cap = 600
        let index = WorkspaceIndex(maxCachedFiles: cap)
        let memoryBefore = peakMemory()
        let started = Date()
        for number in 0..<fileCount {
            let source = (0..<12).map { method in
                """
                class Service\(number)_\(method)(Base):
                    \"\"\"Service \(number).\"\"\"
                    def run(self, request, items=None):
                        result = [item.value for item in (items or [])]
                        self.cache = helper\(number % 50)(request, result)
                        return self.cache
                """
            }.joined(separator: "\n\n")
            let header = "from package\(number % 50).base import Base\nfrom package\(number % 50).util import helper\(number % 50)\n\n"
            await index.upsert(python.index(source: header + source + "\n", path: "package\(number % 50)/mod\(number).py", contentHash: "h\(number)"))
        }
        let seconds = Date().timeIntervalSince(started)
        print("PERF indexed \(fileCount) synthetic Python files in \(String(format: "%.2f", seconds))s, peak RSS +\((peakMemory() - memoryBefore) / 1_048_576) MB")
        #expect(await index.indexedFileCount == cap)
        #expect(seconds < 60)

        let url = FileManager.default.temporaryDirectory.appending(path: "python-scale-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try await index.save(to: url, workspaceKey: "w", revision: "r")
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let restored = WorkspaceIndex(maxCachedFiles: cap)
        #expect(await restored.load(from: url, expectedWorkspaceKey: "w", expectedRevision: "r"))
        #expect(await restored.indexedFileCount == cap)
        print("PERF cache for \(cap) files: \(size / 1024) KB")

        let hits = await restored.searchSymbols(query: "Service1")
        #expect(hits.isEmpty == false)
    }
}
