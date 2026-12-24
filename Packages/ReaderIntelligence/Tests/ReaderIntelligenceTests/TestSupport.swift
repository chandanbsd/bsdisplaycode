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

/// A workspace held in memory, whose files can be edited between two indexing runs.
final class FakeWorkspace: WorkspaceContents, @unchecked Sendable {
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

extension WorkspaceIntelligence {
    /// Keeps everything it saves in one folder of a test.
    init(contents: any WorkspaceContents, rules: FrameworkRuleStore? = nil, transport: any SourceTransport, directory: URL) {
        func folder(_ name: String) -> URL { directory.appending(path: name) }
        self.init(
            contents: contents, rules: rules ?? FrameworkRuleStore(directory: folder("Rules")),
            libraries: LibrarySources(
                java: JavaSourceStore(directory: folder("Java"), transport: transport),
                python: PythonSourceStore(directory: folder("Python"), transport: transport),
                swift: SwiftSourceStore(directory: folder("Swift"), transport: transport),
                rust: RustSourceStore(directory: folder("Rust"), transport: transport),
                go: GoSourceStore(directory: folder("Go"), transport: transport),
                elixir: ElixirSourceStore(directory: folder("Elixir"), transport: transport)
            ),
            indexDirectory: folder("Indexes")
        )
    }
}

/// An indexed workspace as the app opens it, and short forms for following what is in it.
struct OpenWorkspace {
    let contents: FakeWorkspace
    let intelligence: WorkspaceIntelligence
    let overview: ProjectOverview
    let transport = FakeTransport()
    private let directory: TemporaryDirectory

    init(_ files: [String: String]) async throws {
        contents = FakeWorkspace(files)
        directory = try TemporaryDirectory()
        intelligence = WorkspaceIntelligence(contents: contents, transport: transport, directory: directory.url)
        overview = await intelligence.prepare() ?? ProjectOverview()
    }

    /// Where the first `text` in a file leads, in one line, such as `src/lib.rs:3` or `none: …`.
    func follow(_ text: String, _ path: String) async throws -> String {
        let source = try contents.text(at: path) as NSString
        let place = source.range(of: text)
        precondition(place.location != NSNotFound, "'\(text)' is not in \(path)")
        // A string is followed from inside its quotes.
        return switch await intelligence.destination(at: place.location + 1, in: path) {
        case .source(let target): "\(target.filePath):\(target.line)"
        case .candidates(let targets, _): "candidates " + targets.map { "\($0.filePath):\($0.line)" }.joined(separator: " ")
        case .library(let location): "library \(location.packageName) \(location.version)"
        case .documentation(let fallback): "documentation \(fallback.symbolName)"
        case .unavailable(let reason): "none: \(reason)"
        }
    }

    func routes(matching query: String = "/") async -> [String] {
        await intelligence.symbols(matching: query).filter { $0.kind == .route }.compactMap(\.signature)
    }
}
