import Foundation

public enum PythonPackageManager: String, Hashable, Codable, Sendable {
    case poetry
    case uv
    case pip
}

/// A dependency a project declares. `pinnedVersion` is set only when the declaration itself fixes one
/// exact version (`==1.2.3`). A range such as `>=1,<2` pins nothing.
public struct PythonDependency: Hashable, Codable, Sendable, Identifiable {
    public var id: String { "\(group):\(name):\(specifier)" }
    /// The PEP 503 normalised distribution name.
    public let name: String
    public let displayName: String
    public let extras: [String]
    public let specifier: String
    public let marker: String?
    /// `main`, `dev`, `optional:<extra>` or `group:<name>`.
    public let group: String
    /// The group of what the project itself needs, as opposed to its development or optional extras.
    static let mainGroup = "main"
    public let pinnedVersion: String?
    /// A direct reference (URL, git or path) instead of an index requirement.
    public let source: String?

    public init(
        name: String, displayName: String? = nil, extras: [String] = [], specifier: String = "", marker: String? = nil,
        group: String = "main", pinnedVersion: String? = nil, source: String? = nil
    ) {
        self.name = PythonPackageName.normalize(name)
        self.displayName = displayName ?? name
        self.extras = extras
        self.specifier = specifier
        self.marker = marker
        self.group = group
        self.pinnedVersion = pinnedVersion
        self.source = source
    }
}

public struct PythonEntryPoint: Hashable, Codable, Sendable, Identifiable {
    public var id: String { "\(kind):\(name)" }
    public let name: String
    /// `package.module:function`, without any extras.
    public let target: String
    /// `console`, `gui` or an entry-point group name.
    public let kind: String

    public init(name: String, target: String, kind: String) {
        self.name = name
        self.target = target
        self.kind = kind
    }

    public var module: String { String(target.split(separator: ":", maxSplits: 1).first ?? "") }
    public var attribute: String? {
        let parts = target.split(separator: ":", maxSplits: 1)
        return parts.count > 1 ? String(parts[1]) : nil
    }
}

public struct PythonProjectInfo: Hashable, Codable, Sendable, Identifiable {
    public var id: String { filePath }
    public let filePath: String
    public let name: String?
    public let version: String?
    public let requiresPython: String?
    public let buildBackend: String?
    public let manager: PythonPackageManager
    public let dependencies: [PythonDependency]
    public let entryPoints: [PythonEntryPoint]
    /// Import roots the manifest declares, as workspace-relative directories.
    public let sourceRoots: [String]
    /// Workspace member patterns from `[tool.uv.workspace]`.
    public let workspaceMembers: [String]

    public var directory: String { (filePath as NSString).deletingLastPathComponent }
    public var mainDependencies: [PythonDependency] { dependencies.filter { $0.group == PythonDependency.mainGroup } }

    public init(
        filePath: String, name: String? = nil, version: String? = nil, requiresPython: String? = nil,
        buildBackend: String? = nil, manager: PythonPackageManager = .pip, dependencies: [PythonDependency] = [],
        entryPoints: [PythonEntryPoint] = [], sourceRoots: [String] = [], workspaceMembers: [String] = []
    ) {
        self.filePath = filePath
        self.name = name
        self.version = version
        self.requiresPython = requiresPython
        self.buildBackend = buildBackend
        self.manager = manager
        self.dependencies = dependencies
        self.entryPoints = entryPoints
        self.sourceRoots = sourceRoots
        self.workspaceMembers = workspaceMembers
    }
}

public struct PythonRequirementsFile: Hashable, Codable, Sendable, Identifiable {
    public var id: String { filePath }
    public let filePath: String
    public let requirements: [PythonDependency]
    /// Files pulled in with `-r`, as workspace-relative paths.
    public let includes: [String]
    /// Files pulled in with `-c`, as workspace-relative paths.
    public let constraints: [String]

    public init(filePath: String, requirements: [PythonDependency], includes: [String] = [], constraints: [String] = []) {
        self.filePath = filePath
        self.requirements = requirements
        self.includes = includes
        self.constraints = constraints
    }
}

public struct PythonLockedPackage: Hashable, Codable, Sendable, Identifiable {
    public enum Source: String, Hashable, Codable, Sendable {
        case registry
        case git
        case path
        case url
    }

    public var id: String { "\(lockFile):\(name)" }
    public let name: String
    public let version: String?
    public let source: Source
    public let lockFile: String

    public init(name: String, version: String?, source: Source, lockFile: String) {
        self.name = PythonPackageName.normalize(name)
        self.version = version
        self.source = source
        self.lockFile = lockFile
    }
}

/// The version a project fixes for a distribution, and where it says so.
public enum PythonPin: Hashable, Sendable {
    case pinned(version: String, origin: String)
    /// Several projects in the workspace fix different versions and none is nearer to the file.
    case conflicting([String])
    case notPinned
}

public struct PythonProjectSummary: Hashable, Codable, Sendable {
    public var projects: [PythonProjectInfo]
    public var requirementsFiles: [PythonRequirementsFile]
    public var lockedPackages: [PythonLockedPackage]
    public var pythonVersionFiles: [String: String]

    public init(
        projects: [PythonProjectInfo] = [], requirementsFiles: [PythonRequirementsFile] = [],
        lockedPackages: [PythonLockedPackage] = [], pythonVersionFiles: [String: String] = [:]
    ) {
        self.projects = projects
        self.requirementsFiles = requirementsFiles
        self.lockedPackages = lockedPackages
        self.pythonVersionFiles = pythonVersionFiles
    }

    static func reads(_ language: LanguageID, at path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        return switch language {
        case .toml: name == "pyproject.toml"
        case .lockfile: name == "uv.lock" || name == "poetry.lock"
        case .text: PythonProjectParsers.isRequirementsFile(path: path)
        case .pythonVersion: true
        default: false
        }
    }

    /// Adds what a manifest says. A file that is not a Python manifest adds nothing.
    mutating func read(_ text: String, at path: String, as language: LanguageID) {
        guard Self.reads(language, at: path) else { return }
        switch language {
        case .toml: projects.append(PythonProjectParsers.parsePyproject(text, filePath: path))
        case .lockfile: lockedPackages += PythonProjectParsers.parseLockFile(text, filePath: path)
        case .text: requirementsFiles.append(PythonProjectParsers.parseRequirements(text, filePath: path))
        case .pythonVersion: pythonVersionFiles[path] = PythonProjectParsers.parsePythonVersionFile(text)
        default: break
        }
    }

    public var isEmpty: Bool {
        projects.isEmpty && requirementsFiles.isEmpty && lockedPackages.isEmpty && pythonVersionFiles.isEmpty
    }

    /// The Python version the project states for a file, from `.python-version` or `requires-python`.
    /// `nil` when the project states none, so callers never have to guess.
    public func statedPythonVersion(forFile path: String) -> String? {
        for directory in Self.ancestors(of: path) {
            if let version = pythonVersionFiles[directory.isEmpty ? ".python-version" : "\(directory)/.python-version"] {
                return version
            }
            if let project = projects.first(where: { $0.directory == directory }), let requires = project.requiresPython {
                return requires
            }
        }
        return nil
    }

    /// The version fixed for `distribution` for code in `path`. Lock files outrank requirement pins, which
    /// outrank pins in a manifest. The nearest directory wins; a conflict between unrelated projects is
    /// reported and never resolved by choosing one.
    public func pin(for distribution: String, forFile path: String) -> PythonPin {
        let name = PythonPackageName.normalize(distribution)
        let ancestors = Self.ancestors(of: path)

        for directory in ancestors {
            let inDirectory = { (file: String) in (file as NSString).deletingLastPathComponent == directory }
            let locked = lockedPackages.filter { $0.name == name && inDirectory($0.lockFile) && $0.source == .registry }
            if let version = locked.compactMap(\.version).first, let file = locked.first?.lockFile {
                return .pinned(version: version, origin: file)
            }
            for file in requirementsFiles where inDirectory(file.filePath) {
                if let pin = file.requirements.first(where: { $0.name == name })?.pinnedVersion {
                    return .pinned(version: pin, origin: file.filePath)
                }
            }
            if let project = projects.first(where: { $0.directory == directory }),
               let pin = project.dependencies.first(where: { $0.name == name })?.pinnedVersion {
                return .pinned(version: pin, origin: project.filePath)
            }
        }

        // Nothing in an enclosing directory. Fall back to the whole workspace only when it agrees.
        var versions: Set<String> = []
        for package in lockedPackages where package.name == name && package.source == .registry {
            if let version = package.version { versions.insert(version) }
        }
        for file in requirementsFiles {
            if let pin = file.requirements.first(where: { $0.name == name })?.pinnedVersion { versions.insert(pin) }
        }
        if versions.count == 1, let version = versions.first {
            let origin = lockedPackages.first { $0.name == name }?.lockFile
                ?? requirementsFiles.first { $0.requirements.contains { $0.name == name && $0.pinnedVersion != nil } }?.filePath
                ?? ""
            return .pinned(version: version, origin: origin)
        }
        if versions.count > 1 { return .conflicting(versions.sorted()) }
        return .notPinned
    }

    /// Whether any project, requirement or lock file names the distribution at all.
    public func declares(_ distribution: String) -> Bool {
        let name = PythonPackageName.normalize(distribution)
        return projects.contains { $0.dependencies.contains { $0.name == name } }
            || requirementsFiles.contains { $0.requirements.contains { $0.name == name } }
            || lockedPackages.contains { $0.name == name }
    }

    /// Import roots: the project directories, their declared source roots, and a `src` directory that
    /// holds Python files.
    public func importRoots(workspacePaths: [String]) -> [String] {
        var roots: [String] = ["", "src", "lib"]
        func add(_ root: String) { if !roots.contains(root) { roots.append(root) } }
        for project in projects {
            let directory = project.directory
            add(directory)
            for root in project.sourceRoots { add(root) }
            let src = directory.isEmpty ? "src" : "\(directory)/src"
            if workspacePaths.contains(where: { $0.hasPrefix(src + "/") && $0.hasSuffix(".py") }) { add(src) }
        }
        return roots
    }

    static func ancestors(of path: String) -> [String] {
        var directory = (path as NSString).deletingLastPathComponent
        var result: [String] = []
        while true {
            result.append(directory)
            if directory.isEmpty { break }
            directory = (directory as NSString).deletingLastPathComponent
        }
        return result
    }
}
