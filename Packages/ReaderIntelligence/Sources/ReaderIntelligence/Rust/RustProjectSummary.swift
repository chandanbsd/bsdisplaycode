import Foundation

/// The packages of a workspace, the versions its lock files fix, and the Rust versions it asks for.
public struct RustProjectSummary: Sendable {
    public private(set) var packages: [CargoPackage] = []
    public private(set) var lockFiles: [CargoLockFile] = []
    /// The channel of each `rust-toolchain` file, by the file's path.
    public private(set) var toolchains: [String: String] = [:]
    /// What Cargo builds from each package, by the package's manifest.
    public private(set) var targets: [String: [CargoTarget]] = [:]
    /// The `main` functions that programs start from.
    public private(set) var entryPoints: [NavigationTarget] = []

    public init() {}

    static func reads(_ path: String) -> Bool {
        ["Cargo.toml", "Cargo.lock", "rust-toolchain", "rust-toolchain.toml"].contains((path as NSString).lastPathComponent)
    }

    /// - Parameter manifests: The text of each file that `reads` accepts, by path.
    init(manifests: [String: String]) {
        func files(_ name: String) -> [(key: String, value: String)] {
            manifests.filter { ($0.key as NSString).lastPathComponent == name }.sorted { $0.key < $1.key }
        }
        packages = CargoParser.packages(in: Dictionary(uniqueKeysWithValues: files("Cargo.toml").map { ($0.key, $0.value) }))
        lockFiles = files("Cargo.lock").map { CargoParser.lockFile($0.value, at: $0.key) }
        for (path, text) in files("rust-toolchain") + files("rust-toolchain.toml") {
            toolchains[path] = CargoParser.toolchain(text)
        }
    }

    public var isEmpty: Bool { packages.isEmpty && lockFiles.isEmpty && toolchains.isEmpty && entryPoints.isEmpty }

    /// The package whose folder holds a file.
    func package(forFile path: String) -> CargoPackage? {
        WorkspacePath.ancestors(of: path).lazy.compactMap { folder in packages.first { $0.directory == folder } }.first
    }

    /// The lock file of the workspace that a file belongs to.
    func lockFile(forFile path: String) -> CargoLockFile? {
        WorkspacePath.ancestors(of: path).lazy.compactMap { folder in lockFiles.first { $0.directory == folder } }.first
    }

    /// What the nearest `rust-toolchain` file asks for.
    public func toolchain(forFile path: String) -> String? {
        WorkspacePath.ancestors(of: path).lazy.compactMap { folder in
            toolchains.first { ($0.key as NSString).deletingLastPathComponent == folder }?.value
        }.first
    }

    /// The version of a dependency that the project uses, if its lock file or manifest fixes one.
    public func version(of dependency: CargoDependency, in package: CargoPackage) -> String? {
        guard let lock = lockFile(forFile: package.id) else { return dependency.exactVersion }
        let versions = lock.crates.filter { $0.name == dependency.package }
        if versions.count == 1 { return versions[0].version }
        let entry = lock.crates.first { $0.source == .local && $0.name == package.name }
        return entry?.dependencies.map { $0.split(separator: " ") }
            .first { $0.count > 1 && $0[0] == dependency.package }.map { String($0[1]) }
    }

    /// Finds each package's targets, and the functions where its programs start, once the sources are indexed.
    mutating func readTargets(from files: [FileIndexSnapshot]) {
        let sources = Dictionary(uniqueKeysWithValues: files.filter { $0.language == .rust }.map { ($0.filePath, $0) })
        let paths = Set(sources.keys)
        for package in packages { targets[package.id] = package.targets(in: paths) }
        // Without a manifest, `main.rs` is where a program starts.
        let programs = targets.values.flatMap { $0 }.filter { $0.kind == .binary || $0.kind == .example }.map(\.path)
        let loose = packages.isEmpty ? paths.filter { ($0 as NSString).lastPathComponent == "main.rs" } : []
        entryPoints = Set(programs + loose).compactMap { path in
            sources[path]?.declarations.first { $0.name == "main" && $0.kind == .function && $0.enclosingSymbol == nil }
        }
        .sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) }
    }
}
