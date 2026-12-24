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

        await index.insert(FileIndexSnapshot(
            filePath: proto.filePath, language: .swift, contentHash: "h1", declarations: [proto]
        ))
        await index.insert(FileIndexSnapshot(
            filePath: firstFind.filePath, language: .swift, contentHash: "h2", declarations: [firstFind]
        ))
        await index.insert(FileIndexSnapshot(
            filePath: secondFind.filePath, language: .swift, contentHash: "h3", declarations: [secondFind]
        ))

        if case .resolved(let target) = await index.resolveName("Repository") {
            #expect(target.filePath == "Sources/Repository.swift")
        } else {
            Issue.record("Expected unique resolution for Repository")
        }

        if case .ambiguous(let candidates, _) = await index.resolveName("find") {
            #expect(candidates.count == 2)
        } else {
            Issue.record("Expected ambiguous outcome for unqualified find")
        }

        if case .resolved(let target) = await index.resolveName("find", qualifier: "UserRepository") {
            #expect(target.filePath == "Sources/UserRepository.swift")
        } else {
            Issue.record("Expected qualified resolution for UserRepository.find")
        }

        if case .unresolved(let reason) = await index.resolveName("MissingSymbol") {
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
        await index.insert(FileIndexSnapshot(
            filePath: "Sources/Service.swift", language: .swift, contentHash: "v1", declarations: [typeDecl, methodDecl]
        ))

        let outline = await index.outline(of: "Sources/Service.swift")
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
        await index.insert(FileIndexSnapshot(
            filePath: "Sources/Service.swift", language: .swift, contentHash: "v2", declarations: [typeDecl, moved]
        ))

        let oldMatches = await index.symbols(matching: "start")
        let newMatches = await index.symbols(matching: "run")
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

        await index.insert(FileIndexSnapshot(filePath: proto.filePath, language: .swift, contentHash: "a", declarations: [proto]))
        await index.insert(FileIndexSnapshot(filePath: impl.filePath, language: .swift, contentHash: "b", declarations: [impl, greet]))
        await index.insert(FileIndexSnapshot(filePath: caller.filePath, language: .swift, contentHash: "c", declarations: [caller], references: [callRef]))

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
        await index.insert(FileIndexSnapshot(filePath: decl.filePath, language: .swift, contentHash: "h", declarations: [decl]))
        try await index.save(to: fileURL, workspaceKey: "repo-1", revision: "abc123")

        let restored = WorkspaceIndex()
        let wrongRevLoaded = await restored.load(from: fileURL, workspaceKey: "repo-1", revision: "def456")
        #expect(!wrongRevLoaded)
        #expect(await restored.fileCount == 0)

        let matched = await restored.load(from: fileURL, workspaceKey: "repo-1", revision: "abc123")
        #expect(matched)
        #expect(await restored.symbols(matching: "SavedType").count == 1)
    }

    @Test("Refuses new files when it is full, and still updates the files it has")
    func boundedMemory() async {
        let index = WorkspaceIndex(capacity: 2)
        for idx in 1...3 {
            let accepted = await index.insert(FileIndexSnapshot(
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
            #expect(accepted == (idx <= 2))
        }
        #expect(await index.fileCount == 2)
        #expect(await index.symbols(matching: "Type3").isEmpty)
        #expect(await index.insert(FileIndexSnapshot(filePath: "File1.swift", language: .swift, contentHash: "new")))
        #expect(await index.symbols(matching: "Type1").isEmpty)
    }

    @Test("A saved index that lost its end, or whose contents changed, is not used")
    func damagedCache() async throws {
        let folder = try TemporaryDirectory()
        let url = folder.url.appending(path: "index")
        let index = WorkspaceIndex()
        for number in 0..<100 {
            await index.insert(FileIndexSnapshot(filePath: "F\(number).swift", language: .swift, contentHash: "\(number)"))
        }
        try await index.save(to: url, workspaceKey: "w", revision: "r")
        let whole = try Data(contentsOf: url)
        #expect(await WorkspaceIndex().load(from: url, workspaceKey: "w", revision: "r"))
        for length in [0, 3, 40, whole.count / 2, whole.count - 1] {
            try whole.prefix(length).write(to: url)
            #expect(await WorkspaceIndex().load(from: url, workspaceKey: "w", revision: "r") == false, "\(length) bytes")
        }
        // Cut exactly between two chunks, where every chunk that is left is still whole.
        let first = Int(whole[0]) | Int(whole[1]) << 8 | Int(whole[2]) << 16
        let second = whole.dropFirst(4 + first).prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        try whole.prefix(4 + first + 4 + second).write(to: url)
        #expect(await WorkspaceIndex().load(from: url, workspaceKey: "w", revision: "r") == false)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == ["index"])
    }
}
