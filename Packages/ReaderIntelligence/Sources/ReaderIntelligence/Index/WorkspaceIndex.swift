import Foundation

/// The symbols of one workspace or library, and the questions a reader asks about them.
///
/// Files are added and replaced one at a time while the index keeps answering. Each question goes to the
/// `SymbolResolver` for the language of the file it is about.
public actor WorkspaceIndex {
    /// How many files the index holds before it refuses new ones, which bounds its memory.
    public nonisolated let capacity: Int

    private(set) var table = SymbolTable()
    private var javaVisibility = JavaVisibility()
    private var pythonScope = PythonImportScope.workspace(roots: ["", "src", "lib"])
    private var cargoPackages: [CargoPackage] = []
    /// Built when it is first asked for, and again after the files or packages changed.
    private var rustModules: RustModuleGraph?
    private var goModules: [GoModule] = []
    private var goWorkspaceFiles: [GoWorkspaceFile] = []
    /// Built like `rustModules`.
    private var goPackages: GoPackageGraph?
    private var mixProjects: [String] = []
    /// Built like `rustModules`.
    private var elixirModules: ElixirModuleGraph?
    /// The files that rockspecs give the names of modules.
    private var luaModules: [String: String] = [:]
    /// Built like `rustModules`.
    private var luaGraph: LuaModuleGraph?
    private var frameworkResults = FrameworkResults.none
    private var workspaceFiles = WorkspaceFiles()

    public init(capacity: Int = 5_000) {
        self.capacity = max(1, capacity)
    }

    // MARK: - Files

    public var fileCount: Int { table.files.count }

    public func file(at path: String) -> FileIndexSnapshot? { table.files[path] }

    /// Adds or replaces a file. Returns `false` when the index is full and does not know the file yet.
    @discardableResult
    public func insert(_ file: FileIndexSnapshot) -> Bool {
        guard table.files[file.filePath] != nil || table.files.count < capacity else { return false }
        table.insert(file)
        forgetGraphs()
        return true
    }

    public func remove(path: String) {
        table.remove(path: path)
        forgetGraphs()
    }

    private func forgetGraphs() {
        rustModules = nil
        goPackages = nil
        elixirModules = nil
        luaGraph = nil
    }

    /// Forgets every file that is not in `paths`, and returns whether there were any.
    public func keepOnly(_ paths: Set<String>) -> Bool {
        let stale = table.files.keys.filter { !paths.contains($0) }
        for path in stale { remove(path: path) }
        return !stale.isEmpty
    }

    func setJavaVisibility(_ visibility: JavaVisibility) {
        javaVisibility = visibility
    }

    func setPythonScope(_ scope: PythonImportScope) {
        pythonScope = scope
    }

    func setCargoPackages(_ packages: [CargoPackage]) {
        cargoPackages = packages
        rustModules = nil
    }

    func setGoModules(_ modules: [GoModule], workspaceFiles: [GoWorkspaceFile]) {
        goModules = modules
        goWorkspaceFiles = workspaceFiles
        goPackages = nil
    }

    /// - Parameter folders: Where the workspace has a `mix.exs`.
    func setMixProjects(_ folders: [String]) {
        mixProjects = folders
    }

    /// - Parameter modules: The files that rockspecs give the names of modules.
    func setLuaModules(_ modules: [String: String]) {
        luaModules = modules
        luaGraph = nil
    }

    /// Every file that the workspace shows, for names that are paths.
    func setWorkspaceFiles(_ files: WorkspaceFiles) {
        workspaceFiles = files
    }

    /// Tells the resolvers what the functions of frameworks return.
    func setFrameworkResults(_ results: FrameworkResults) {
        frameworkResults = results
    }

    // MARK: - Symbols

    /// Declarations whose name contains `query`: exact names first, then names that start with it. The keys of
    /// configuration files come after everything that code declares, since every project has many called `name`.
    public func symbols(matching query: String, limit: Int = 50) -> [SymbolDeclaration] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return [] }
        var ranked = [[SymbolDeclaration]](repeating: [], count: 6)
        for name in table.declarations.names {
            let candidate = name.lowercased()
            guard candidate.contains(query) else { continue }
            let rank = candidate == query ? 0 : candidate.hasPrefix(query) ? 1 : 2
            for declaration in table.declarations[name] {
                ranked[ConfigLanguageProvider.languages.contains(declaration.language) ? rank + 3 : rank].append(declaration)
            }
        }
        return Array(ranked.lazy.flatMap { $0.sorted(by: SymbolDeclaration.isOrderedBefore) }.prefix(limit))
    }

    public func outline(of path: String) -> [OutlineNode] {
        OutlineNode.outline(of: table.files[path]?.declarations ?? [])
    }

    func reference(at offset: Int, in path: String) -> SymbolReference? {
        table.reference(at: offset, in: path)
    }

    /// What the reference at an offset leads to, or `nil` when there is none.
    public func resolveReference(at offset: Int, in path: String) -> ReferenceResolution? {
        guard let file = table.files[path], let reference = table.reference(at: offset, in: path) else { return nil }
        return resolver(for: file.language).resolve(reference, in: file)
    }

    public func references(to declaration: SymbolDeclaration) -> [NavigationTarget] {
        resolver(for: declaration.language).references(to: declaration)
    }

    public func typeHierarchy(for declaration: SymbolDeclaration) -> TypeHierarchy {
        resolver(for: declaration.language).typeHierarchy(for: declaration)
    }

    public func callHierarchy(for declaration: SymbolDeclaration) -> CallHierarchy {
        resolver(for: declaration.language).callHierarchy(for: declaration)
    }

    private func resolver(for language: LanguageID) -> any SymbolResolver {
        switch language {
        case .java: JavaResolver(table: table, visibility: javaVisibility)
        case .python: pythonResolver
        case .rust: rustResolver
        case .go: goResolver
        case .elixir, .elixirTemplate, .eex: elixirResolver
        case .lua: luaResolver
        case .yaml, .toml, .dockerfile, .unitFile: ConfigResolver(table: table, files: workspaceFiles)
        default: NameResolver(table: table)
        }
    }

    var pythonResolver: PythonResolver { PythonResolver(table: table, scope: pythonScope) }

    var rustResolver: RustResolver {
        let modules = rustModules ?? RustModuleGraph(packages: cargoPackages, table: table)
        rustModules = modules
        return RustResolver(table: table, graph: modules, results: frameworkResults)
    }

    var goResolver: GoResolver {
        let packages = goPackages ?? GoPackageGraph(modules: goModules, workspaceFiles: goWorkspaceFiles, table: table)
        goPackages = packages
        return GoResolver(table: table, graph: packages, results: frameworkResults)
    }

    var elixirResolver: ElixirResolver {
        let modules = elixirModules ?? ElixirModuleGraph(table: table)
        elixirModules = modules
        return ElixirResolver(table: table, graph: modules, results: frameworkResults, projects: mixProjects)
    }

    var luaResolver: LuaResolver {
        let graph = luaGraph ?? LuaModuleGraph(table: table, modules: luaModules)
        luaGraph = graph
        return LuaResolver(table: table, graph: graph, results: frameworkResults)
    }

    /// The resolvers of the languages that framework relations can read.
    var frameworkResolvers: [any FrameworkResolver] { [pythonResolver, rustResolver, goResolver, elixirResolver, luaResolver] }

    // MARK: - Saving

    /// Encoding a large index takes seconds, so it runs off the actor while the index keeps answering.
    public func save(to url: URL, workspaceKey: String, revision: String) async throws {
        let files = table.files.values.sorted { $0.filePath < $1.filePath }
        let index = PersistedWorkspaceIndex(workspaceKey: workspaceKey, revision: revision, files: files)
        try await Task.detached(priority: .utility) { try index.write(to: url) }.value
    }

    /// Replaces the contents with a saved index of the same workspace revision, if there is one.
    @discardableResult
    public func load(from url: URL, workspaceKey: String, revision: String) -> Bool {
        guard let saved = PersistedWorkspaceIndex.read(from: url, workspaceKey: workspaceKey, revision: revision)
        else { return false }
        table = SymbolTable()
        forgetGraphs()
        for file in saved.files.prefix(capacity) { table.insert(file) }
        return true
    }
}
