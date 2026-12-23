import Foundation
import ReaderIntelligence

/// Ambiguous navigation choices surfaced when a reference has multiple plausible destinations.
struct NavigationCandidates: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let reason: String
    let origin: ReadingLocation
    let targets: [NavigationTarget]
}

/// On-device intelligence coordinator for non-Roslyn ecosystems (starting with Swift & Apple projects).
/// Runs incrementally on its own actor so browsing stays responsive while indexing large workspaces.
actor WorkspaceIntelligence {
    private var index = WorkspaceIndex()
    private var ruleEngine = FrameworkRuleEngine()
    private var importedModules: Set<String> = []
    private var workspacePaths: [String] = []
    private var pythonSummary = PythonProjectSummary()
    private var routeSymbols: [SymbolDeclaration] = []

    private(set) var javaRelationships: [JavaRelationship] = []
    private(set) var javaFrameworks: [String] = []
    private(set) var javaProjects: [JavaProject] = []
    private(set) var javaFiles: [String: SourceFile] = [:]
    private(set) var javaEntries: [NavigationTarget] = []

    private var loadedPersistedRules = false

    func prepare(workspace: SourceWorkspace) async -> AppleProjectSummary {
        loadPersistedUserRulesIfNeeded()
        let nextIndex = WorkspaceIndex()
        var cacheChanged = false
        let key = workspace.repository?.id.uuidString ?? workspace.root.path
        let revision = workspace.repository?.revision ?? "folder"
        await nextIndex.load(from: indexCacheURL(key: key), expectedWorkspaceKey: key, expectedRevision: revision)
        var manifests: [String: String] = [:]
        for file in workspace.files where file.language?.id == .maven || file.language?.id == .gradle {
            manifests[file.path] = try? workspace.text(of: file)
        }
        let projects = JavaProject.parse(manifests)
        var external: [String: SourceFile] = [:]
        var sources: [String: String] = [:]
        for dependency in Set(projects.flatMap(\.dependencies)) {
            if let url = dependency.sourceURL { sources[url.absoluteString] = JavaSources.folder(dependency)?.path }
            for file in JavaSources.files(dependency) { external[file.path] = file }
        }
        await nextIndex.setJavaProjects(projects, sources: sources)
        let paths = workspace.files.map(\.path)
        let allFiles = Array(external.values) + workspace.files
        let count = await nextIndex.indexedFileCount
        await nextIndex.retainOnly(paths: Set(allFiles.map(\.path)))
        cacheChanged = await nextIndex.indexedFileCount != count
        var entries: [NavigationTarget] = []
        func entryPoints(_ snapshot: FileIndexSnapshot) -> [NavigationTarget] {
            guard snapshot.language == .java else { return [] }
            return snapshot.declarations.filter {
                $0.name == "main" && $0.kind == .method && $0.modifiers.contains("static")
            }.map { NavigationTarget(declaration: $0) }
        }
        var allImports: Set<String> = []

        var xcodeProjects: [XcodeProjectInfo] = []
        var workspaceRefs: [String] = []
        var schemes: [String] = []
        var swiftPackages: [SwiftPackageManifestInfo] = []
        var packagePins: [SwiftPackagePin] = []
        var cocoaPods: [CocoaPodDependency] = []
        var xcconfigs: [XCConfigInfo] = []
        var python = PythonProjectSummary()

        for file in allFiles {
            guard !Task.isCancelled else { return AppleProjectSummary() }
            guard let lang = file.language?.id else { continue }
            if let provider = LanguageRegistry.builtIn.provider(for: lang) {
                // A Git snapshot is immutable. Reuse its complete index, including
                // framework calls. Manifests still need the separate project parser.
                let cached = await nextIndex.snapshot(for: file.path)
                let isManifest = file.name.lowercased() == "package.swift"
                if let cached, workspace.repository != nil, !isManifest {
                    allImports.formUnion(cached.imports)
                    entries += entryPoints(cached)
                    continue
                }
                guard let text = try? workspace.text(of: file) else {
                    await nextIndex.removeFile(at: file.path)
                    continue
                }
                let hash = WorkspaceIndex.contentHash(of: text)
                let snapshot: FileIndexSnapshot
                if let cached, cached.contentHash == hash {
                    snapshot = cached
                } else {
                    snapshot = provider.index(source: text, path: file.path, contentHash: hash)
                    await nextIndex.upsert(snapshot)
                    cacheChanged = true
                }
                allImports.formUnion(snapshot.imports)
                entries += entryPoints(snapshot)
                if isManifest {
                    swiftPackages.append(AppleProjectParsers.parsePackageSwift(text, filePath: file.path))
                }
                continue
            }
            switch lang {
            case .xcodeProject:
                if let text = try? workspace.text(of: file) {
                    xcodeProjects.append(AppleProjectParsers.parsePBXProj(text, filePath: file.path))
                }
            case .xcodeWorkspace:
                if let text = try? workspace.text(of: file) {
                    workspaceRefs.append(contentsOf: AppleProjectParsers.parseWorkspaceData(text))
                }
            case .xcodeScheme:
                schemes.append(AppleProjectParsers.parseSchemeName(fromPath: file.path))
            case .xcconfig:
                if let text = try? workspace.text(of: file) {
                    xcconfigs.append(AppleProjectParsers.parseXCConfig(text, filePath: file.path))
                }
            case .swiftPackageResolved:
                if let data = try? Data(contentsOf: workspace.url(of: file)) {
                    packagePins.append(contentsOf: AppleProjectParsers.parsePackageResolved(data))
                }
            case .podfile:
                if file.name.lowercased() == "podfile", let text = try? workspace.text(of: file) {
                    cocoaPods.append(contentsOf: AppleProjectParsers.parsePodfile(text))
                }
            case .toml:
                if file.name.lowercased() == "pyproject.toml", let text = try? workspace.text(of: file) {
                    python.projects.append(PythonProjectParsers.parsePyproject(text, filePath: file.path))
                }
            case .lockfile:
                if ["uv.lock", "poetry.lock"].contains(file.name.lowercased()), let text = try? workspace.text(of: file) {
                    python.lockedPackages.append(contentsOf: PythonProjectParsers.parseLockFile(text, filePath: file.path))
                }
            case .text:
                if PythonProjectParsers.isRequirementsFile(path: file.path), let text = try? workspace.text(of: file) {
                    python.requirementsFiles.append(PythonProjectParsers.parseRequirements(text, filePath: file.path))
                }
            case .pythonVersion:
                if let text = try? workspace.text(of: file), let version = PythonProjectParsers.parsePythonVersionFile(text) {
                    python.pythonVersionFiles[file.path] = version
                }
            default:
                break
            }
        }

        guard !Task.isCancelled else { return AppleProjectSummary() }
        if cacheChanged {
            try? await nextIndex.save(to: indexCacheURL(key: key), workspaceKey: key, revision: revision)
        }

        var schemas: [String: String] = [:]
        if workspace.files.contains(where: { $0.language?.id == .java }) {
            var remaining = 2_000_000
            for file in workspace.files where file.path.hasSuffix(".sql") && remaining > 0 {
                guard let size = try? workspace.url(of: file).resourceValues(forKeys: [.fileSizeKey]).fileSize,
                      size <= remaining, let text = try? workspace.text(of: file) else { continue }
                remaining -= size
                schemas[file.path] = text
            }
        }
        self.javaRelationships = await nextIndex.javaRelationships(schemas: schemas)
        self.javaFrameworks = [
            ("org.springframework.", "Spring"), ("jakarta.", "Jakarta EE"), ("org.hibernate.", "Hibernate")
        ].compactMap { prefix, name in allImports.contains(where: { $0.hasPrefix(prefix) }) ? name : nil }
        self.javaProjects = projects
        self.javaFiles = external
        self.javaEntries = entries
        await nextIndex.setPythonImportRoots(python.importRoots(workspacePaths: paths))
        self.pythonSummary = python
        self.index = nextIndex
        self.routeSymbols = await nextIndex.frameworkRoutes(rules: relationRules())
        self.workspacePaths = paths
        self.importedModules = allImports
        let summary = AppleProjectSummary(
            xcodeProjects: xcodeProjects,
            workspaceReferences: Array(Set(workspaceRefs)).sorted(),
            schemes: Array(Set(schemes)).sorted(),
            swiftPackages: swiftPackages,
            packagePins: packagePins,
            cocoaPods: cocoaPods,
            xcconfigs: xcconfigs
        )
        return summary
    }

    func resolveWithContext(at offset: Int, in file: SourceFile) async -> (
        outcome: NavigationOutcome, referenceName: String?, imports: [String], external: ExternalSymbolReference?
    ) {
        guard let snapshot = await index.snapshot(for: file.path) else {
            return (.unresolved(reason: "There is no indexed reference at this position."), nil, [], nil)
        }
        // A string such as a template or route name follows a framework relation. Nothing else is at that spot.
        if snapshot.language == .python, let outcome = await index.resolveFrameworkRelation(
            at: offset, in: file.path, rules: relationRules(), workspaceFiles: workspacePaths
        ) {
            return (outcome, nil, snapshot.imports, nil)
        }
        guard let ref = await index.reference(at: offset, in: file.path) else {
            return (.unresolved(reason: "There is no indexed reference at this position."), nil, [], nil)
        }
        if let call = snapshot.frameworkCalls.first(where: { $0.range.contains(utf16Offset: offset) }),
           let outcome = ruleEngine.resolveIfApplicable(
               callName: call.callName, argumentLabel: call.argumentLabel,
               literalValue: call.literalValue, language: snapshot.language, workspaceFiles: workspacePaths
           ) {
            return (outcome, nil, snapshot.imports, nil)
        }

        guard let resolution = await index.resolveReference(at: offset, in: file.path) else {
            return (.unresolved(reason: "There is no indexed reference at this position."), nil, [], nil)
        }
        return (resolution.outcome, ref.name, snapshot.imports, resolution.external)
    }

    func pythonProjectSummary() -> PythonProjectSummary { pythonSummary }

    func resolveEntryPoint(_ entry: PythonEntryPoint, manifest: String) async -> ReferenceResolution {
        await index.resolvePythonEntryPoint(entry, manifest: manifest)
    }

    func outline(for filePath: String) async -> [OutlineNode] {
        await index.fileOutline(for: filePath)
    }

    func searchSymbols(query: String) async -> [SymbolDeclaration] {
        let found = await index.searchSymbols(query: query)
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return found }
        let routes = routeSymbols.filter { $0.qualifiedName.lowercased().contains(needle) }.prefix(20)
        return found + routes
    }

    private func relationRules() -> [FrameworkRelationRule] {
        ruleEngine.packs.flatMap(\.relations)
    }

    private func refreshRoutes() async {
        routeSymbols = await index.frameworkRoutes(rules: relationRules())
    }

    func frameworks() -> [FrameworkRulePack] {
        ruleEngine.detectFrameworks(workspaceFiles: workspacePaths, imports: importedModules)
    }

    func allRulePacks() -> [FrameworkRulePack] {
        loadPersistedUserRulesIfNeeded()
        return ruleEngine.packs
    }

    func importRulePack(from data: Data) async throws -> FrameworkRulePack {
        loadPersistedUserRulesIfNeeded()
        let previousPacks = ruleEngine.packs
        let pack = try ruleEngine.importPack(from: data, origin: .userImported)
        do {
            try persistUserRulePack(data: data, id: pack.id)
        } catch {
            ruleEngine = FrameworkRuleEngine(packs: previousPacks)
            throw error
        }
        await refreshRoutes()
        return pack
    }

    func removeRulePack(id: String) async throws {
        loadPersistedUserRulesIfNeeded()
        guard ruleEngine.packs.contains(where: { $0.id == id && $0.origin != .builtIn }) else { return }
        let url = ruleFileURL(for: id)
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        ruleEngine.removePack(id: id)
        await refreshRoutes()
    }

    func findReferences(to symbol: SymbolDeclaration) async -> [NavigationTarget] {
        await index.findReferences(to: symbol)
    }

    func typeHierarchy(for declaration: SymbolDeclaration) async -> TypeHierarchy {
        await index.typeHierarchy(for: declaration)
    }

    func callHierarchy(for declaration: SymbolDeclaration) async -> CallHierarchy {
        await index.callHierarchy(for: declaration)
    }

    private func loadPersistedUserRulesIfNeeded() {
        guard !loadedPersistedRules else { return }
        loadedPersistedRules = true
        let dir = userRulesDirectory()
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return
        }
        for url in urls where url.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: url) {
                _ = try? ruleEngine.importPack(from: data, origin: .userImported)
            }
        }
    }

    private func ruleFileURL(for id: String) -> URL {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        let sanitized = String(id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        let hash = WorkspaceIndex.contentHash(of: id).prefix(12)
        return userRulesDirectory().appending(path: "\(sanitized)-\(hash).json")
    }

    private func persistUserRulePack(data: Data, id: String) throws {
        let dir = userRulesDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try data.write(to: ruleFileURL(for: id), options: .atomic)
    }

    private func userRulesDirectory() -> URL {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        var dir = support.appending(path: "FrameworkRules", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    private func indexCacheURL(key: String) -> URL {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        var dir = support.appending(path: "Indexes", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        let hash = WorkspaceIndex.contentHash(of: key).prefix(16)
        return dir.appending(path: "\(hash).json")
    }
}
