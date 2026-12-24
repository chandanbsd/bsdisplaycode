import Foundation

/// Where following a name in the source leads.
public enum Destination: Sendable {
    /// A file of the workspace, or a saved Java library file by its absolute path.
    case source(NavigationTarget)
    /// Several places that fit equally well, for the reader to choose from.
    case candidates([NavigationTarget], reason: String)
    /// Downloaded library source.
    case library(LibraryLocation)
    /// No source can be shown, but there is official documentation or an explanation.
    case documentation(ExternalSymbolFallback)
    case unavailable(reason: String)
}

/// The places library source comes from. Every open workspace shares them.
public struct LibrarySources: Sendable {
    public let java: JavaSourceStore
    public let python: PythonSourceStore
    public let swift: SwiftSourceStore
    public let rust: RustSourceStore
    public let go: GoSourceStore
    public let elixir: ElixirSourceStore

    public init(
        java: JavaSourceStore, python: PythonSourceStore, swift: SwiftSourceStore, rust: RustSourceStore, go: GoSourceStore,
        elixir: ElixirSourceStore
    ) {
        self.java = java
        self.python = python
        self.swift = swift
        self.rust = rust
        self.go = go
        self.elixir = elixir
    }
}

/// Answers questions about one open workspace: its projects, its symbols and where a name leads.
///
/// `prepare()` indexes the workspace. Any question asked meanwhile waits for it, so an answer never comes from
/// half an index.
public actor WorkspaceIntelligence {
    private static let maxRouteResults = 20

    private let contents: any WorkspaceContents
    private let rules: FrameworkRuleStore
    private let libraries: LibrarySources
    private let indexDirectory: URL

    private var index = WorkspaceIndex()
    private var overview = ProjectOverview()
    private var imports: Set<String> = []
    private var preparation: Task<ProjectOverview?, Never>?
    /// Routes found with a set of rules. They are found again when an imported pack changes the rules.
    private var routes: (rules: [FrameworkRelationRule], symbols: [SymbolDeclaration])?

    public init(
        contents: any WorkspaceContents, rules: FrameworkRuleStore, libraries: LibrarySources, indexDirectory: URL
    ) {
        self.contents = contents
        self.rules = rules
        self.libraries = libraries
        self.indexDirectory = indexDirectory
    }

    // MARK: - Indexing

    /// Indexes the workspace, or brings its index up to date after library sources were added. Returns `nil` when it
    /// was cancelled, and then keeps what it knew before.
    public func prepare() async -> ProjectOverview? {
        preparation?.cancel()
        let task = Task { await build() }
        preparation = task
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private func build() async -> ProjectOverview? {
        let builder = WorkspaceIndexBuilder(
            contents: contents, javaSources: libraries.java,
            cacheURL: Self.cacheURL(for: contents.identity.key, in: indexDirectory)
        )
        guard let result = await builder.build() else { return nil }
        let engine = await rules.engine
        guard !Task.isCancelled else { return nil }
        await result.index.setFrameworkResults(engine.results)
        guard !Task.isCancelled else { return nil }
        index = result.index
        imports = result.imports
        overview = result.overview
        overview.frameworks = engine.detectFrameworks(workspaceFiles: contents.paths, imports: imports)
        routes = nil
        return overview
    }

    private func waitUntilPrepared() async {
        _ = await preparation?.value
    }

    /// Forgets the saved index of a workspace that was removed.
    public static func discardIndex(ofWorkspace key: String, in directory: URL) {
        try? FileManager.default.removeItem(at: cacheURL(for: key, in: directory))
    }

    private static func cacheURL(for key: String, in directory: URL) -> URL {
        directory.appending(path: "\(ContentHash.hex(of: key).prefix(16)).index")
    }

    // MARK: - Symbols

    public func outline(of path: String) async -> [OutlineNode] {
        await waitUntilPrepared()
        return await index.outline(of: path)
    }

    /// Declarations by name, followed by framework routes by method or path.
    public func symbols(matching query: String) async -> [SymbolDeclaration] {
        await waitUntilPrepared()
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let routes = await currentRoutes().filter { $0.qualifiedName.localizedCaseInsensitiveContains(query) }
        return await index.symbols(matching: query) + routes.prefix(Self.maxRouteResults)
    }

    private func currentRoutes() async -> [SymbolDeclaration] {
        let relations = await rules.engine.relations
        if let routes, routes.rules == relations { return routes.symbols }
        let symbols = await index.frameworkResolvers.flatMap { navigator($0, relations).routes() }
        routes = (relations, symbols)
        return symbols
    }

    public func references(to declaration: SymbolDeclaration) async -> [NavigationTarget] {
        await waitUntilPrepared()
        return await index.references(to: declaration)
    }

    public func typeHierarchy(for declaration: SymbolDeclaration) async -> TypeHierarchy {
        await waitUntilPrepared()
        return await index.typeHierarchy(for: declaration)
    }

    public func callHierarchy(for declaration: SymbolDeclaration) async -> CallHierarchy {
        await waitUntilPrepared()
        return await index.callHierarchy(for: declaration)
    }

    /// The framework packs that apply, after a reader imported or removed one.
    public func frameworks() async -> [FrameworkRulePack] {
        await waitUntilPrepared()
        let engine = await rules.engine
        await index.setFrameworkResults(engine.results)
        return engine.detectFrameworks(workspaceFiles: contents.paths, imports: imports)
    }

    // MARK: - Following names

    public func destination(at offset: Int, in path: String) async -> Destination {
        await waitUntilPrepared()
        guard let file = await index.file(at: path) else { return .unavailable(reason: Self.noReference) }
        if let outcome = await frameworkOutcome(at: offset, in: file) { return Destination(outcome) }
        guard let reference = await index.reference(at: offset, in: path),
              let resolution = await index.resolveReference(at: offset, in: path) else {
            return .unavailable(reason: Self.noReference)
        }
        guard case .unresolved = resolution.outcome else { return Destination(resolution.outcome) }
        return await externalDestination(of: reference, in: file, external: resolution.external)
            ?? Destination(resolution.outcome)
    }

    private static let noReference = "There is no indexed reference at this position."

    /// Where the function or class that a manifest's entry point names is declared.
    public func destination(of entryPoint: PythonEntryPoint, inManifest path: String) async -> Destination {
        await waitUntilPrepared()
        let resolver = await index.pythonResolver
        return Destination(resolver.resolveObject(
            module: entryPoint.module, attribute: entryPoint.attribute, from: path
        ).outcome)
    }

    private func frameworkOutcome(at offset: Int, in file: FileIndexSnapshot) async -> NavigationOutcome? {
        let engine = await rules.engine
        if let resolver = await index.frameworkResolvers.first(where: { $0.covers(file.language) }) {
            return navigator(resolver, engine.relations).destination(at: offset, in: file.filePath)
        }
        guard let call = file.frameworkCalls.first(where: { $0.range.contains(utf16Offset: offset) }) else { return nil }
        return engine.destination(of: call, language: file.language, workspaceFiles: contents.paths)
    }

    private func navigator(
        _ resolver: any FrameworkResolver, _ relations: [FrameworkRelationRule]
    ) -> FrameworkRelationNavigator {
        FrameworkRelationNavigator(resolver: resolver, rules: relations, workspaceFiles: contents.paths)
    }

    /// Looks outside the workspace for a name it does not declare. Returns `nil` when there is nothing to offer.
    private func externalDestination(
        of reference: SymbolReference, in file: FileIndexSnapshot, external: ExternalSymbolReference?
    ) async -> Destination? {
        switch file.language {
        case .java:
            return JavaDocumentation.fallback(for: reference.name, imports: file.imports, projects: overview.java.projects)
                .map(Destination.documentation)
        case .python:
            guard let external else { return nil }
            switch await libraries.python.locate(external, fromFile: file.filePath, summary: overview.python) {
            case .found(let location): return .library(location)
            case .unavailable(let unavailable): return .unavailable(reason: unavailable.reason)
            }
        case .rust:
            guard let external else { return nil }
            return Destination(await libraries.rust.locate(external, fromFile: file.filePath, summary: overview.rust))
        case .go:
            guard let external else { return nil }
            return Destination(await libraries.go.locate(external, fromFile: file.filePath, summary: overview.go))
        case .lua:
            return external.flatMap { LuaDocumentation.fallback(for: $0.dotted, fromFile: file.filePath, summary: overview.lua) }
                .map(Destination.documentation)
        case .elixir, .elixirTemplate, .eex:
            guard let external else { return nil }
            if let erlang = ErlangDocumentation.fallback(for: external.dotted, lockFile: overview.elixir.lockFile(forFile: file.filePath)) {
                return .documentation(erlang)
            }
            return Destination(await libraries.elixir.locate(external, fromFile: file.filePath, summary: overview.elixir))
        case .swift:
            guard let source = SwiftSourceCatalog.file(declaring: reference.name) else {
                return AppleDocumentation.covers(file.imports)
                    ? .documentation(AppleDocumentation.fallback(for: reference.name, imports: file.imports)) : nil
            }
            do {
                return .library(try await libraries.swift.location(of: source))
            } catch {
                return .documentation(AppleDocumentation.fallback(
                    for: reference.name, imports: file.imports, downloadFailure: error.localizedDescription
                ))
            }
        default:
            return nil
        }
    }

    // MARK: - Library downloads

    /// Downloads what the projects of a language depend on at exact versions, for offline reading. Returns the
    /// failures by name.
    public func downloadDependencies(of language: LanguageID) async -> [String: String] {
        await waitUntilPrepared()
        return switch language {
        case .python: await libraries.python.prefetchPinnedDependencies(summary: overview.python)
        case .rust: await libraries.rust.downloadDependencies(of: overview.rust)
        case .go: await libraries.go.downloadDependencies(of: overview.go)
        case .elixir: await libraries.elixir.downloadDependencies(of: overview.elixir)
        default: [:]
        }
    }

    /// Downloads a Java library's sources and indexes them with the workspace.
    public func downloadJavaSources(_ release: JavaRelease) async throws -> ProjectOverview? {
        try await libraries.java.download(release)
        return await prepare()
    }
}

private extension Destination {
    init(_ lookup: LibraryLookup) {
        switch lookup {
        case .found(let location): self = .library(location)
        case .unavailable(let reason): self = .unavailable(reason: reason)
        }
    }

    init(_ outcome: NavigationOutcome) {
        switch outcome {
        case .resolved(let target): self = .source(target)
        case .ambiguous(let targets, let reason): self = .candidates(targets, reason: reason)
        case .unresolved(let reason): self = .unavailable(reason: reason)
        }
    }
}
