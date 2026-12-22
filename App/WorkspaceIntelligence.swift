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
    private var frameworkCallsByFile: [String: [FrameworkCallSite]] = [:]
    private var workspacePaths: [String] = []
    private(set) var projectSummary = AppleProjectSummary()
    private(set) var detectedFrameworks: [FrameworkRulePack] = []

    private var loadedPersistedRules = false

    func prepare(workspace: SourceWorkspace) async -> AppleProjectSummary {
        loadPersistedUserRulesIfNeeded()
        let nextIndex = WorkspaceIndex()
        let key = workspaceKey(for: workspace)
        let revision = workspace.repository?.revision ?? "folder"
        let cacheURL = indexCacheURL(key: key)
        if revision != "folder" {
            _ = await nextIndex.load(from: cacheURL, expectedWorkspaceKey: key, expectedRevision: revision)
        }

        let paths = workspace.files.map(\.path)
        var callsByFile: [String: [FrameworkCallSite]] = [:]
        var allImports: Set<String> = []

        var xcodeProjects: [XcodeProjectInfo] = []
        var workspaceRefs: [String] = []
        var schemes: [String] = []
        var swiftPackages: [SwiftPackageManifestInfo] = []
        var packagePins: [SwiftPackagePin] = []
        var cocoaPods: [CocoaPodDependency] = []
        var xcconfigs: [XCConfigInfo] = []

        for file in workspace.files {
            guard let lang = file.language?.id else { continue }
            switch lang {
            case .swift:
                guard let text = try? workspace.text(of: file) else { continue }
                let hash = WorkspaceIndex.contentHash(of: text)
                let (snapshot, calls) = SwiftIndexer.index(source: text, path: file.path, contentHash: hash)
                await nextIndex.upsert(snapshot)
                callsByFile[file.path] = calls
                allImports.formUnion(snapshot.imports)
                if file.name.lowercased() == "package.swift" {
                    swiftPackages.append(AppleProjectParsers.parsePackageSwift(text, filePath: file.path))
                }
            case .objectiveC, .objectiveCpp, .c, .cpp, .metal:
                guard let text = try? workspace.text(of: file) else { continue }
                let hash = WorkspaceIndex.contentHash(of: text)
                let snapshot = CFamilyLanguageProvider(languageID: lang).index(source: text, path: file.path, contentHash: hash)
                await nextIndex.upsert(snapshot)
                allImports.formUnion(snapshot.imports)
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
            default:
                break
            }
        }

        await nextIndex.retainOnly(paths: Set(paths))
        if revision != "folder" {
            try? await nextIndex.save(to: cacheURL, workspaceKey: key, revision: revision)
        }

        self.index = nextIndex
        self.workspacePaths = paths
        self.frameworkCallsByFile = callsByFile
        self.detectedFrameworks = ruleEngine.detectFrameworks(workspaceFiles: paths, imports: allImports)
        let summary = AppleProjectSummary(
            xcodeProjects: xcodeProjects,
            workspaceReferences: Array(Set(workspaceRefs)).sorted(),
            schemes: Array(Set(schemes)).sorted(),
            swiftPackages: swiftPackages,
            packagePins: packagePins,
            cocoaPods: cocoaPods,
            xcconfigs: xcconfigs
        )
        self.projectSummary = summary
        return summary
    }

    func resolveWithContext(at offset: Int, in file: SourceFile) async -> (outcome: NavigationOutcome, referenceName: String?, imports: [String]) {
        let outcome = await resolve(at: offset, in: file)
        let ref = await index.reference(at: offset, in: file.path)
        let imports = await index.snapshot(for: file.path)?.imports ?? []
        return (outcome, ref?.name, imports)
    }

    func resolve(at offset: Int, in file: SourceFile) async -> NavigationOutcome {
        // First check if the tap is on a known framework call site (e.g. `Image("Logo")`).
        if let calls = frameworkCallsByFile[file.path],
           let call = calls.first(where: { $0.range.contains(utf16Offset: offset) }),
           let language = file.language?.id {
            let fwOutcome = ruleEngine.resolve(
                callName: call.callName,
                argumentLabel: call.argumentLabel,
                literalValue: call.literalValue,
                language: language,
                workspaceFiles: workspacePaths
            )
            switch fwOutcome {
            case .resolved, .ambiguous:
                return fwOutcome
            case .unresolved(let reason):
                // If a rule matched this call name but the argument was computed, surface that explanation directly.
                if reason.contains("computed") || reason.contains("Blocked") {
                    return fwOutcome
                }
            }
        }

        guard let ref = await index.reference(at: offset, in: file.path) else {
            return .unresolved(reason: "There is no indexed declaration or reference at this position.")
        }

        return await index.resolveDefinition(
            symbolName: ref.name,
            fromFile: file.path,
            enclosingSymbol: ref.enclosingSymbol,
            qualifier: ref.qualifier
        )
    }

    func outline(for filePath: String) async -> [OutlineNode] {
        await index.fileOutline(for: filePath)
    }

    func searchSymbols(query: String) async -> [SymbolDeclaration] {
        await index.searchSymbols(query: query)
    }

    func frameworks() -> [FrameworkRulePack] {
        detectedFrameworks
    }

    func allRulePacks() -> [FrameworkRulePack] {
        loadPersistedUserRulesIfNeeded()
        return ruleEngine.packs
    }

    func importRulePack(from data: Data) throws -> FrameworkRulePack {
        loadPersistedUserRulesIfNeeded()
        let previousPacks = ruleEngine.packs
        let pack = try ruleEngine.importPack(from: data, origin: .userImported)
        do {
            try persistUserRulePack(data: data, id: pack.id)
        } catch {
            ruleEngine = FrameworkRuleEngine(packs: previousPacks)
            throw error
        }
        return pack
    }

    func removeRulePack(id: String) -> Bool {
        loadPersistedUserRulesIfNeeded()
        let removed = ruleEngine.removePack(id: id)
        if removed {
            try? FileManager.default.removeItem(at: ruleFileURL(for: id))
        }
        return removed
    }

    func findReferences(named name: String) async -> [NavigationTarget] {
        await index.findReferences(named: name)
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

    private func workspaceKey(for workspace: SourceWorkspace) -> String {
        workspace.repository?.id.uuidString ?? workspace.root.standardizedFileURL.path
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
