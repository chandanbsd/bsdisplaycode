import Foundation

/// What a workspace's manifests and sources say about its projects. It is replaced as a whole after indexing, so a
/// screen never mixes two states of the workspace.
public struct ProjectOverview: Sendable {
    public internal(set) var apple = AppleProjectSummary()
    public internal(set) var java = JavaProjectSummary()
    public internal(set) var python = PythonProjectSummary()
    public internal(set) var rust = RustProjectSummary()
    public internal(set) var go = GoProjectSummary()
    public internal(set) var elixir = ElixirProjectSummary()
    public internal(set) var lua = LuaProjectSummary()
    /// The framework rule packs that apply here.
    public internal(set) var frameworks: [FrameworkRulePack] = []
    /// Files left out of symbol search and navigation because the index was full.
    public internal(set) var unindexedFileCount = 0

    public init() {}

    /// The same overview after the rule packs changed.
    public func withFrameworks(_ frameworks: [FrameworkRulePack]) -> ProjectOverview {
        var overview = self
        overview.frameworks = frameworks
        return overview
    }
}

public struct JavaProjectSummary: Sendable {
    public internal(set) var projects: [JavaProject] = []
    public internal(set) var frameworks: [String] = []
    /// The `main` methods in the workspace.
    public internal(set) var entryPoints: [NavigationTarget] = []
    public internal(set) var relationships: [JavaRelationship] = []
    /// The library each downloaded source file belongs to, by absolute path.
    public internal(set) var libraryFiles: [String: JavaRelease] = [:]
    /// The libraries whose sources are on this device.
    public internal(set) var savedReleases: Set<JavaRelease> = []

    public init() {}

    public var isEmpty: Bool {
        projects.isEmpty && frameworks.isEmpty && entryPoints.isEmpty && relationships.isEmpty
    }
}
