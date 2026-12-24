import Foundation

/// The Mix projects of a workspace, the lock files that fix their dependencies, and where their applications start.
public struct ElixirProjectSummary: Sendable {
    public private(set) var projects: [MixProject] = []
    public private(set) var lockFiles: [MixLockFile] = []
    /// The Elixir release that each `.tool-versions` names, by its path.
    private var toolVersions: [String: String] = [:]
    /// The modules that applications start with.
    public private(set) var entryPoints: [NavigationTarget] = []

    public init() {}

    static func reads(_ language: LanguageID, at path: String) -> Bool {
        language == .toolVersions || ["mix.exs", "mix.lock"].contains((path as NSString).lastPathComponent)
    }

    /// - Parameter manifests: The text of each file that `reads` accepts, by path.
    init(manifests: [String: String]) {
        for (path, text) in manifests.sorted(by: { $0.key < $1.key }) where !Self.isDependency(path) {
            switch (path as NSString).lastPathComponent {
            case "mix.exs": if let project = MixParser.project(text, at: path) { projects.append(project) }
            case "mix.lock": lockFiles.append(MixParser.lockFile(text, at: path))
            default: toolVersions[path] = ToolVersions.version(of: "elixir", in: text)
            }
        }
    }

    /// Whether a file belongs to a dependency that Mix fetched, and which has a manifest of its own.
    private static func isDependency(_ path: String) -> Bool { path.hasPrefix("deps/") || path.contains("/deps/") }

    public var isEmpty: Bool { projects.isEmpty && lockFiles.isEmpty }

    /// The project whose folder holds a file.
    func project(forFile path: String) -> MixProject? {
        WorkspacePath.ancestors(of: path).lazy.compactMap { folder in projects.first { $0.directory == folder } }.first
    }

    /// The lock file nearest to a file. The projects of an umbrella share the one at its top.
    func lockFile(forFile path: String) -> MixLockFile? {
        WorkspacePath.ancestors(of: path).lazy.compactMap { folder in
            lockFiles.first { ($0.path as NSString).deletingLastPathComponent == folder }
        }.first
    }

    /// The Elixir release that code in a file runs on.
    func toolchain(forFile path: String) -> ElixirToolchain.Selection {
        let stated = WorkspacePath.ancestors(of: path).lazy.compactMap { folder in
            toolVersions.first { ($0.key as NSString).deletingLastPathComponent == folder }?.value
        }.first
        return ElixirToolchain.select(exact: stated, requirement: project(forFile: path)?.elixir)
    }

    /// The version of a dependency that a build uses, for display.
    public func version(of dependency: MixDependency, in project: MixProject) -> String? {
        lockFile(forFile: project.id)?.packages.first { $0.app == dependency.name }?.version ?? dependency.exactVersion
    }

    mutating func readEntryPoints(from files: [FileIndexSnapshot]) {
        let names = Set(projects.compactMap(\.startModule))
        entryPoints = files.filter { $0.language == .elixir && !Self.isDependency($0.filePath) }.flatMap(\.declarations)
            .filter { $0.kind == .module && names.contains($0.qualifiedName) }
            .sorted(by: SymbolDeclaration.isOrderedBefore).map { declaration in
                NavigationTarget(
                    id: declaration.id, title: declaration.qualifiedName, subtitle: declaration.filePath, filePath: declaration.filePath,
                    offset: declaration.range.offset, line: declaration.range.line, symbolKind: .module
                )
            }
    }
}

/// `.tool-versions`, in which asdf and mise keep the version of each tool.
enum ToolVersions {
    static func version(of tool: String, in text: String) -> String? {
        for line in text.split(whereSeparator: \.isNewline) {
            let words = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
            if words.count >= 2, words[0] == tool { return String(words[1]) }
        }
        return nil
    }
}

/// Which release of Elixir a project uses, from what it states.
enum ElixirToolchain {
    enum Selection: Hashable, Sendable {
        /// A release such as `1.17.3`, and why it was chosen when the project names no single one.
        case release(String, note: String?)
        case unavailable(reason: String)
    }

    private static let exact = TextPattern(#"^(\d+\.\d+\.\d+(?:-rc\.\d+)?)(?:-otp-\d+)?$"#)
    private static let oldest = TextPattern(#"(\d+\.\d+(?:\.\d+)?(?:-rc\.\d+)?)"#)

    /// - Parameters:
    ///   - exact: What a `.tool-versions` file names.
    ///   - requirement: What `elixir:` in `mix.exs` asks for.
    static func select(exact: String?, requirement: String?) -> Selection {
        if let release = exact.flatMap(Self.exact.firstCapture) { return .release(release, note: nil) }
        guard let requirement, let version = oldest.firstCapture(in: requirement) else {
            return .unavailable(
                reason: "The project states no Elixir version, so no standard library source was chosen. Add `elixir:` to mix.exs, or a .tool-versions file."
            )
        }
        let release = version.split(separator: ".").count == 2 ? "\(version).0" : version
        return .release(release, note: "The project supports Elixir \(requirement), so this is the oldest version it allows.")
    }
}
