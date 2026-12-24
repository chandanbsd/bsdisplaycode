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
                if !path.split(separator: "/").contains("vendor"), let module = GoModuleParser.module(text, at: path) {
                    modules.append(module)
                }
            case "go.work": workspaceFiles.append(GoModuleParser.workspaceFile(text, at: path))
            case "go.sum", "go.work.sum": checksums[path] = GoModuleParser.checksums(text)
            default: versionFiles[path] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    public var isEmpty: Bool { modules.isEmpty && workspaceFiles.isEmpty && entryPoints.isEmpty }

    mutating func readEntryPoints(from files: [FileIndexSnapshot]) {
        entryPoints = files.filter { $0.go?.package == "main" && !$0.filePath.hasPrefix("vendor/") }.flatMap(\.declarations)
            .filter { $0.name == "main" && $0.kind == .function }
            .sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) }
    }
}
