import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("WorkspaceIndex")
struct WorkspaceIndexTests {
    @Test("Resolves unique, ambiguous, and unresolved definitions honestly")
    func navigationOutcomes() async {
        let index = WorkspaceIndex()
        let proto = SymbolDeclaration(
            name: "Repository",
            kind: .protocol,
            language: .swift,
            filePath: "Sources/Repository.swift",
            range: SourceRange(offset: 0, length: 10, line: 1, column: 1)
        )
        let firstFind = SymbolDeclaration(
            name: "find",
            kind: .method,
            language: .swift,
            filePath: "Sources/UserRepository.swift",
            range: SourceRange(offset: 40, length: 4, line: 3, column: 10),
            enclosingSymbol: "UserRepository"
        )
        let secondFind = SymbolDeclaration(
            name: "find",
            kind: .method,
            language: .swift,
            filePath: "Sources/OrderRepository.swift",
            range: SourceRange(offset: 40, length: 4, line: 3, column: 10),
            enclosingSymbol: "OrderRepository"
        )

        await index.upsert(FileIndexSnapshot(
            filePath: proto.filePath, language: .swift, contentHash: "h1", declarations: [proto]
        ))
        await index.upsert(FileIndexSnapshot(
            filePath: firstFind.filePath, language: .swift, contentHash: "h2", declarations: [firstFind]
        ))
        await index.upsert(FileIndexSnapshot(
            filePath: secondFind.filePath, language: .swift, contentHash: "h3", declarations: [secondFind]
        ))

        if case .resolved(let target) = await index.resolveDefinition(symbolName: "Repository") {
            #expect(target.filePath == "Sources/Repository.swift")
        } else {
            Issue.record("Expected unique resolution for Repository")
        }

        if case .ambiguous(let candidates, _) = await index.resolveDefinition(symbolName: "find") {
            #expect(candidates.count == 2)
        } else {
            Issue.record("Expected ambiguous outcome for unqualified find")
        }

        if case .resolved(let target) = await index.resolveDefinition(symbolName: "find", qualifier: "UserRepository") {
            #expect(target.filePath == "Sources/UserRepository.swift")
        } else {
            Issue.record("Expected qualified resolution for UserRepository.find")
        }

        if case .unresolved(let reason) = await index.resolveDefinition(symbolName: "MissingSymbol") {
            #expect(reason.contains("MissingSymbol"))
        } else {
            Issue.record("Expected unresolved outcome for MissingSymbol")
        }
    }

    @Test("Builds nested file outlines and incremental updates replace stale declarations")
    func outlineAndIncrementalUpdate() async {
        let index = WorkspaceIndex()
        let typeDecl = SymbolDeclaration(
            name: "Service",
            kind: .struct,
            language: .swift,
            filePath: "Sources/Service.swift",
            range: SourceRange(offset: 0, length: 7, line: 1, column: 8)
        )
        let methodDecl = SymbolDeclaration(
            name: "start",
            kind: .method,
            language: .swift,
            filePath: "Sources/Service.swift",
            range: SourceRange(offset: 30, length: 5, line: 2, column: 10),
            enclosingSymbol: "Service"
        )
        await index.upsert(FileIndexSnapshot(
            filePath: "Sources/Service.swift", language: .swift, contentHash: "v1", declarations: [typeDecl, methodDecl]
        ))

        let outline = await index.fileOutline(for: "Sources/Service.swift")
        #expect(outline.count == 1)
        #expect(outline[0].children.count == 1)
        #expect(outline[0].children[0].declaration.name == "start")

        let moved = SymbolDeclaration(
            name: "run",
            kind: .method,
            language: .swift,
            filePath: "Sources/Service.swift",
            range: SourceRange(offset: 50, length: 3, line: 4, column: 10),
            enclosingSymbol: "Service"
        )
        await index.upsert(FileIndexSnapshot(
            filePath: "Sources/Service.swift", language: .swift, contentHash: "v2", declarations: [typeDecl, moved]
        ))

        let oldMatches = await index.searchSymbols(query: "start")
        let newMatches = await index.searchSymbols(query: "run")
        #expect(oldMatches.isEmpty)
        #expect(newMatches.count == 1)
    }

    @Test("Computes type and call hierarchies across files")
    func hierarchies() async {
        let index = WorkspaceIndex()
        let proto = SymbolDeclaration(
            name: "Greeter", kind: .protocol, language: .swift,
            filePath: "Sources/Greeter.swift", range: SourceRange(offset: 0, length: 7, line: 1, column: 10)
        )
        let impl = SymbolDeclaration(
            name: "ConsoleGreeter", kind: .struct, language: .swift,
            filePath: "Sources/ConsoleGreeter.swift", range: SourceRange(offset: 0, length: 14, line: 1, column: 8),
            conformances: ["Greeter"]
        )
        let greet = SymbolDeclaration(
            name: "greet", kind: .method, language: .swift,
            filePath: "Sources/ConsoleGreeter.swift", range: SourceRange(offset: 40, length: 5, line: 2, column: 10),
            enclosingSymbol: "ConsoleGreeter"
        )
        let caller = SymbolDeclaration(
            name: "main", kind: .function, language: .swift,
            filePath: "Sources/App.swift", range: SourceRange(offset: 0, length: 4, line: 1, column: 6)
        )
        let callRef = SymbolReference(
            name: "greet", filePath: "Sources/App.swift",
            range: SourceRange(offset: 20, length: 5, line: 2, column: 5),
            enclosingSymbol: "main", kind: .call
        )

        await index.upsert(FileIndexSnapshot(filePath: proto.filePath, language: .swift, contentHash: "a", declarations: [proto]))
        await index.upsert(FileIndexSnapshot(filePath: impl.filePath, language: .swift, contentHash: "b", declarations: [impl, greet]))
        await index.upsert(FileIndexSnapshot(filePath: caller.filePath, language: .swift, contentHash: "c", declarations: [caller], references: [callRef]))

        let typeHierarchy = await index.typeHierarchy(for: proto)
        #expect(typeHierarchy.subtypes.map(\.title) == ["ConsoleGreeter"])

        let callHierarchy = await index.callHierarchy(for: greet)
        #expect(callHierarchy.callers.map(\.title) == ["main"])

        let callerHierarchy = await index.callHierarchy(for: caller)
        #expect(callerHierarchy.callees.map(\.title) == ["greet"])
    }

    @Test("Persists and restores matching revisions while ignoring stale revisions")
    func persistence() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fileURL = dir.appending(path: "index.json")
        defer { try? FileManager.default.removeItem(at: dir) }

        let index = WorkspaceIndex()
        let decl = SymbolDeclaration(
            name: "SavedType", kind: .struct, language: .swift,
            filePath: "Sources/SavedType.swift", range: SourceRange(offset: 0, length: 9, line: 1, column: 8)
        )
        await index.upsert(FileIndexSnapshot(filePath: decl.filePath, language: .swift, contentHash: "h", declarations: [decl]))
        try await index.save(to: fileURL, workspaceKey: "repo-1", revision: "abc123")

        let restored = WorkspaceIndex()
        let wrongRevLoaded = await restored.load(from: fileURL, expectedWorkspaceKey: "repo-1", expectedRevision: "def456")
        #expect(!wrongRevLoaded)
        #expect(await restored.indexedFileCount == 0)

        let matched = await restored.load(from: fileURL, expectedWorkspaceKey: "repo-1", expectedRevision: "abc123")
        #expect(matched)
        #expect(await restored.searchSymbols(query: "SavedType").count == 1)
    }

    @Test("Enforces bounded memory cache eviction")
    func boundedMemory() async {
        let index = WorkspaceIndex(maxCachedFiles: 2)
        for idx in 1...3 {
            await index.upsert(FileIndexSnapshot(
                filePath: "File\(idx).swift",
                language: .swift,
                contentHash: "h\(idx)",
                declarations: [
                    SymbolDeclaration(
                        name: "Type\(idx)", kind: .struct, language: .swift,
                        filePath: "File\(idx).swift", range: SourceRange(offset: 0, length: 5, line: 1, column: 8)
                    ),
                ]
            ))
        }
        #expect(await index.indexedFileCount == 2)
        #expect(await index.searchSymbols(query: "Type1").isEmpty)
        #expect(await index.searchSymbols(query: "Type3").count == 1)
    }
}
