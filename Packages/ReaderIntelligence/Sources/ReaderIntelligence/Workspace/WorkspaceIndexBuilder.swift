import Foundation

/// Reads a workspace once and produces its index and project overview.
///
/// Files whose contents are already in the saved index are reused. The rest are read and indexed a few at a time, so
/// a large workspace uses several cores without holding all of its text in memory.
struct WorkspaceIndexBuilder: Sendable {
    struct Result: Sendable {
        let index: WorkspaceIndex
        let overview: ProjectOverview
        /// Every module and package that any file imports.
        let imports: Set<String>
    }

    private static let maxConcurrentFiles = 4
    /// How much SQL is read to connect Java entities to their tables.
    private static let maxSchemaBytes = 2_000_000
    /// Files of a folder can change, so their saved index is checked against each file's contents.
    private static let folderRevision = "folder"

    let contents: any WorkspaceContents
    let javaSources: JavaSourceStore
    let cacheURL: URL

    /// Returns `nil` when the task was cancelled.
    func build() async -> Result? {
        var overview = ProjectOverview()
        readManifests(into: &overview)
        let library = librarySources(of: overview.java.projects)
        overview.java.libraryFiles = library.files
        overview.java.savedReleases = Set(library.folders.keys)

        let index = WorkspaceIndex()
        let identity = contents.identity
        let revision = identity.revision ?? Self.folderRevision
        await index.load(from: cacheURL, workspaceKey: identity.key, revision: revision)
        await index.setJavaVisibility(JavaVisibility(overview.java.projects, libraries: library.folders))
        await index.setPythonScope(.workspace(roots: overview.python.importRoots(workspacePaths: contents.paths)))
        await index.setCargoPackages(overview.rust.packages)
        await index.setLuaModules(overview.lua.modules)
        await index.setMixProjects(overview.elixir.projects.map(\.directory))
        await index.setGoModules(overview.go.modules, workspaceFiles: overview.go.workspaceFiles)

        await index.setWorkspaceFiles(WorkspaceFiles(contents.paths))

        // A full index leaves out what comes last, so library files come after the reader's own.
        let files = Self.indexable(contents.paths, capacity: index.capacity)
            + library.files.keys.sorted().filter { Self.provider(for: $0) != nil }
        let indexed = files.prefix(index.capacity)
        overview.unindexedFileCount = files.count - indexed.count
        var changed = await index.keepOnly(Set(indexed))
        guard let updated = await update(index, with: Array(indexed)) else { return nil }
        changed = changed || updated
        if changed { try? await index.save(to: cacheURL, workspaceKey: identity.key, revision: revision) }

        let snapshots = await Array(index.table.files.values)
        var imports = snapshots.reduce(into: Set<String>()) { $0.formUnion($1.imports) }
        readJavaSources(snapshots, imports: imports, into: &overview.java)
        overview.rust.readTargets(from: snapshots)
        overview.go.readEntryPoints(from: snapshots)
        overview.elixir.readEntryPoints(from: snapshots)
        overview.lua.readEntryPoints(from: snapshots)
        // Rust code can use a dependency by its full path, without importing it.
        imports.formUnion(overview.rust.packages.flatMap(\.dependencies).map { CargoPackage.crateName(of: $0.package) })
        return Task.isCancelled ? nil : Result(index: index, overview: overview, imports: imports)
    }

    private static func provider(for path: String) -> (any LanguageProvider)? {
        let registry = LanguageRegistry.builtIn
        return registry.descriptor(forPath: path).flatMap { registry.provider(for: $0.id) }
    }

    /// The files with names to follow, the most useful first. A large project can fill the index with code, so a part of
    /// it is kept for the configuration nearest to the top, where a project says how it is built and run.
    static func indexable(_ paths: [String], capacity: Int) -> [String] {
        let readable = paths.filter { provider(for: $0) != nil }
        let configuration = readable.filter(isConfiguration).enumerated().sorted { first, second in
            let depths = [first, second].map { $0.element.count { $0 == "/" } }
            return depths[0] == depths[1] ? first.offset < second.offset : depths[0] < depths[1]
        }.map(\.element)
        let kept = configuration.prefix(capacity / 10)
        return kept + readable.filter { !isConfiguration($0) } + configuration.dropFirst(kept.count)
    }

    private static func isConfiguration(_ path: String) -> Bool {
        LanguageRegistry.builtIn.descriptor(forPath: path).map { ConfigLanguageProvider.languages.contains($0.id) } ?? false
    }

    // MARK: - Manifests

    private func readManifests(into overview: inout ProjectOverview) {
        var javaManifests: [String: String] = [:]
        var rustManifests: [String: String] = [:]
        var goManifests: [String: String] = [:]
        var elixirManifests: [String: String] = [:]
        var luaManifests: [String: String] = [:]
        for path in contents.paths {
            guard let language = LanguageRegistry.builtIn.descriptor(forPath: path)?.id else { continue }
            let isJavaManifest = language == .maven || language == .gradle
            let isRustManifest = RustProjectSummary.reads(path)
            let isGoManifest = GoProjectSummary.reads(language)
            let isLuaManifest = LuaProjectSummary.reads(path)
            let isElixirManifest = ElixirProjectSummary.reads(language, at: path)
            guard isJavaManifest || isRustManifest || isGoManifest || isElixirManifest || isLuaManifest || AppleProjectSummary.reads(language, at: path)
                || PythonProjectSummary.reads(language, at: path), let text = try? contents.text(at: path) else { continue }
            if isJavaManifest { javaManifests[path] = text }
            if isRustManifest { rustManifests[path] = text }
            if isGoManifest { goManifests[path] = text }
            if isElixirManifest { elixirManifests[path] = text }
            if isLuaManifest { luaManifests[path] = text }
            overview.apple.read(text, at: path, as: language)
            overview.python.read(text, at: path, as: language)
        }
        overview.java.projects = JavaProject.parse(javaManifests)
        overview.rust = RustProjectSummary(manifests: rustManifests)
        overview.go = GoProjectSummary(manifests: goManifests)
        overview.elixir = ElixirProjectSummary(manifests: elixirManifests)
        overview.lua = LuaProjectSummary(manifests: luaManifests)
    }

    /// The saved source archives of the releases these projects declare: each one's folder, and each file's release.
    private func librarySources(
        of projects: [JavaProject]
    ) -> (folders: [JavaRelease: String], files: [String: JavaRelease]) {
        var folders: [JavaRelease: String] = [:]
        var files: [String: JavaRelease] = [:]
        for release in Set(projects.flatMap(\.dependencies).compactMap(\.release)) where javaSources.isSaved(release) {
            folders[release] = javaSources.folder(for: release).path
            for path in javaSources.files(of: release) { files[path] = release }
        }
        return (folders, files)
    }

    private func readJavaSources(
        _ files: [FileIndexSnapshot], imports: Set<String>, into summary: inout JavaProjectSummary
    ) {
        let files = files.filter { $0.language == .java && summary.libraryFiles[$0.filePath] == nil }
        guard !files.isEmpty else { return }
        summary.frameworks = JavaRelationships.frameworks(importedBy: imports)
        summary.relationships = JavaRelationships.find(in: files, schemas: readSchemas())
        summary.entryPoints = files.flatMap(\.declarations)
            .filter { $0.name == "main" && $0.kind == .method && $0.modifiers.contains("static") }
            .sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) }
    }

    private func readSchemas() -> [String: String] {
        var remaining = Self.maxSchemaBytes
        var schemas: [String: String] = [:]
        for path in contents.paths where path.lowercased().hasSuffix(".sql") {
            guard let size = contents.size(of: path), size <= remaining, let text = try? contents.text(at: path)
            else { continue }
            remaining -= size
            schemas[path] = text
        }
        return schemas
    }

    // MARK: - Files

    private enum Change: Sendable {
        case none
        case indexed(FileIndexSnapshot)
        case unreadable(String)
    }

    /// Indexes the files the index does not have yet. Returns whether anything changed, or `nil` when cancelled.
    private func update(_ index: WorkspaceIndex, with paths: [String]) async -> Bool? {
        let known = await index.table.files
        // Snapshots and downloaded libraries never change, so a file that is known is up to date.
        let isImmutable = contents.identity.revision != nil
        var pending = paths.filter { known[$0] == nil || !(isImmutable || $0.hasPrefix("/")) }[...]
        var changed = false
        await withTaskGroup(of: Change.self) { group in
            func startNext() {
                guard let path = pending.popFirst() else { return }
                group.addTask(priority: .utility) { read(path, known: known[path]) }
            }
            for _ in 0..<Self.maxConcurrentFiles { startNext() }
            while let change = await group.next() {
                if Task.isCancelled { break }
                switch change {
                case .none: break
                case .indexed(let file):
                    await index.insert(file)
                    changed = true
                case .unreadable(let path):
                    await index.remove(path: path)
                    changed = true
                }
                startNext()
            }
            group.cancelAll()
        }
        return Task.isCancelled ? nil : changed
    }

    private func read(_ path: String, known: FileIndexSnapshot?) -> Change {
        guard !Task.isCancelled, let provider = Self.provider(for: path) else { return .none }
        let text = path.hasPrefix("/") ? try? String(contentsOfFile: path, encoding: .utf8) : try? contents.text(at: path)
        guard let text else { return known == nil ? .none : .unreadable(path) }
        let hash = ContentHash.hex(of: text)
        if known?.contentHash == hash { return .none }
        return .indexed(provider.index(source: text, path: path, contentHash: hash))
    }
}
