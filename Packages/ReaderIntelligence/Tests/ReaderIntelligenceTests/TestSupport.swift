import Foundation
@testable import ReaderIntelligence

// Short forms for questions the tests ask that the app asks through `WorkspaceIntelligence`.

extension WorkspaceIndex {
    /// Resolves a name as Swift code outside any type would.
    func resolveName(_ name: String, qualifier: String? = nil) -> NavigationOutcome {
        let range = SourceRange(offset: 0, length: name.utf16.count, line: 1, column: 1)
        let reference = SymbolReference(name: name, filePath: "Test.swift", range: range, qualifier: qualifier)
        let file = FileIndexSnapshot(filePath: "Test.swift", language: .swift, contentHash: "")
        return NameResolver(table: table).resolve(reference, in: file).outcome
    }

    func followFrameworkRelation(
        at offset: Int, in path: String, rules: [FrameworkRelationRule], workspaceFiles: [String]
    ) -> NavigationOutcome? {
        FrameworkRelationNavigator(resolver: pythonResolver, rules: rules, workspaceFiles: workspaceFiles)
            .destination(at: offset, in: path)
    }

    func routes(rules: [FrameworkRelationRule]) -> [SymbolDeclaration] {
        FrameworkRelationNavigator(resolver: pythonResolver, rules: rules, workspaceFiles: []).routes()
    }
}

extension FrameworkRuleEngine {
    /// Follows `callName(argumentLabel: "literalValue")`, or a computed argument when the literal is `nil`.
    func follow(
        _ callName: String, label: String? = nil, literal: String?, language: LanguageID = .swift, files: [String] = []
    ) -> NavigationOutcome? {
        let range = SourceRange(offset: 0, length: 0, line: 1, column: 1)
        let call = FrameworkCallSite(
            callName: callName, argumentLabel: label, literalValue: literal, range: range, filePath: ""
        )
        return destination(of: call, language: language, workspaceFiles: files)
    }
}

/// Serves fixtures by URL, records what was asked for, and can be switched offline.
final class FakeTransport: SourceTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: SourceResponse] = [:]
    private var requested: [String] = []
    private var offline = false

    var requests: [String] { lock.withLock { requested } }

    func serve(_ url: String, _ body: Data, status: Int = 200) {
        lock.withLock { responses[url] = SourceResponse(status: status, data: body) }
    }

    func serve(_ url: String, text: String) { serve(url, Data(text.utf8)) }

    func goOffline() { lock.withLock { offline = true } }

    func get(_ url: URL, maxBytes: Int) async throws -> SourceResponse {
        let response: SourceResponse? = lock.withLock {
            requested.append(url.absoluteString)
            return offline ? nil : responses[url.absoluteString] ?? SourceResponse(status: 404, data: Data())
        }
        guard let response else { throw URLError(.notConnectedToInternet) }
        return response
    }
}

/// A folder that is deleted with the value.
final class TemporaryDirectory {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}
