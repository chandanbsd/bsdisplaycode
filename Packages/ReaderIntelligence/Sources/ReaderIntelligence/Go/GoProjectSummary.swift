import Foundation

/// The modules of a workspace, the checksums that fix their dependencies, and where its programs start.
public struct GoProjectSummary: Sendable {
    public private(set) var modules: [GoModule] = []
    public private(set) var workspaceFiles: [GoWorkspaceFile] = []
    /// The checksums of each `go.sum`, by its path.
    private(set) var checksums: [String: [String: String]] = [:]
    /// The release each `.go-version` file names, by its path.
    private var versionFiles: [String: String] = [:]
    /// The `main` functions that programs start from.
    public private(set) var entryPoints: [NavigationTarget] = []

    public init() {}

    static func reads(_ language: LanguageID) -> Bool { [.goModule, .goChecksums, .goVersion].contains(language) }

    /// - Parameter manifests: The text of each file in a format that `reads` accepts, by path.
    init(manifests: [String: String]) {
        for (path, text) in manifests.sorted(by: { $0.key < $1.key }) {
            switch (path as NSString).lastPathComponent.lowercased() {
            case "go.mod":
                // A copied dependency has a manifest of its own, which is not one of the workspace's modules.
                if !Self.isVendored(path), let module = GoModuleParser.module(text, at: path) {
                    modules.append(module)
                }
            case "go.work": workspaceFiles.append(GoModuleParser.workspaceFile(text, at: path))
            case "go.sum", "go.work.sum": checksums[path] = GoModuleParser.checksums(text)
            default: versionFiles[path] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    /// Whether a file belongs to a copied dependency. Every module can have a `vendor` folder of its own.
    private static func isVendored(_ path: String) -> Bool { path.split(separator: "/").contains("vendor") }

    public var isEmpty: Bool { modules.isEmpty && workspaceFiles.isEmpty && entryPoints.isEmpty }

    // MARK: - Versions

    /// The module whose folder holds a file.
    func module(forFile path: String) -> GoModule? {
        WorkspacePath.ancestors(of: path).lazy.compactMap { folder in modules.first { $0.directory == folder } }.first
    }

    private func workspaceFile(of module: GoModule) -> GoWorkspaceFile? {
        workspaceFiles.first { $0.folders.contains(module.directory) }
    }

    /// The release of Go that code in a file is built with.
    func toolchain(forFile path: String) -> GoToolchain.Selection {
        let module = module(forFile: path)
        let workspace = module.flatMap(workspaceFile)
        let stated = WorkspacePath.ancestors(of: path).lazy.compactMap { folder in
            versionFiles.first { ($0.key as NSString).deletingLastPathComponent == folder }?.value
        }.first
        return GoToolchain.select(
            exact: stated ?? workspace?.toolchain ?? module?.toolchain, oldest: workspace?.goVersion ?? module?.goVersion
        )
    }

    /// The version of each module that a build of a file's module uses. A `go.work` builds several modules with the
    /// highest version that any of them requires.
    private func versions(for module: GoModule) -> [String: String] {
        let workspace = workspaceFile(of: module)
        let built = workspace.map { file in modules.filter { file.folders.contains($0.directory) } } ?? [module]
        return built.flatMap(\.requirements).reduce(into: [:]) { versions, requirement in
            let known = versions[requirement.path]
            if known.map({ GoVersion.isLower($0, requirement.version) }) ?? true { versions[requirement.path] = requirement.version }
        }
    }

    /// The version of a required module that a build uses, for display.
    public func version(of requirement: GoRequirement, in module: GoModule) -> String {
        versions(for: module)[requirement.path] ?? requirement.version
    }

    /// The modules that can provide a package, the most specific first.
    func releases(providing path: String, forFile file: String) -> [GoRelease] {
        guard let module = module(forFile: file) else { return [] }
        let replacements = (workspaceFile(of: module)?.replacements ?? []) + module.replacements
        let versions = versions(for: module)
        return versions.keys.filter { WorkspacePath.contains(path, in: $0) }.sorted { $0.count > $1.count }.map { name in
            let version = versions[name] ?? ""
            let replacement = replacements.first { $0.path == name && ($0.version ?? version) == version }
            let target = replacement?.target ?? name
            let targetVersion = replacement?.targetVersion ?? version
            return GoRelease(
                importPath: name, path: target, version: targetVersion, checksum: checksum(of: target, targetVersion, near: module),
                replacedBy: replacement?.isFolder == true ? target : nil
            )
        }
    }

    private func checksum(of path: String, _ version: String, near module: GoModule) -> String? {
        let key = "\(path) \(version)"
        return checksums["\(WorkspacePath.joining(module.directory, "go.sum"))"]?[key]
            ?? checksums.sorted { $0.key < $1.key }.lazy.compactMap { $0.value[key] }.first
    }

    // MARK: - Programs

    mutating func readEntryPoints(from files: [FileIndexSnapshot]) {
        entryPoints = files.filter { $0.go?.package == "main" && !Self.isVendored($0.filePath) }.flatMap(\.declarations)
            .filter { $0.name == "main" && $0.kind == .function }
            .sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) }
    }
}
