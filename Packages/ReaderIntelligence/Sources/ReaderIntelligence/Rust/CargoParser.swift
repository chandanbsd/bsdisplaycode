import Foundation

/// Reads Cargo's files as data. A build script is source like any other and is never run.
enum CargoParser {
    /// What a workspace manifest offers its members.
    private struct Workspace {
        let directory: String
        let package: TOMLValue?
        let dependencies: TOMLValue?
        /// Folders that `[patch.crates-io]` puts in place of published crates, by crate.
        let patches: [String: String]
    }

    /// - Parameter manifests: The text of each `Cargo.toml`, by path.
    static func packages(in manifests: [String: String]) -> [CargoPackage] {
        let documents = manifests.mapValues { TOMLValue.table(TOMLDocument.parse($0)) }
        let workspaces = documents.compactMap { path, document in
            document["workspace"].map {
                let directory = (path as NSString).deletingLastPathComponent
                let patches = document[path: "patch", "crates-io"]?.tableValue ?? [:]
                return Workspace(
                    directory: directory, package: $0["package"], dependencies: $0["dependencies"],
                    patches: patches.compactMapValues { $0["path"]?.stringValue.map { WorkspacePath.joining(directory, $0) } }
                )
            }
        }
        return documents.sorted { $0.key < $1.key }.compactMap { path, document in
            let directory = (path as NSString).deletingLastPathComponent
            let workspace = workspaces.filter { WorkspacePath.contains(directory, in: $0.directory) }
                .max { $0.directory.count < $1.directory.count }
            return package(document, at: path, in: workspace)
        }
    }

    private static func package(_ document: TOMLValue, at path: String, in workspace: Workspace?) -> CargoPackage? {
        guard let package = document["package"] ?? document["project"], let name = package["name"]?.stringValue else {
            return nil
        }
        // `version.workspace = true` takes the value from the workspace.
        func field(_ key: String) -> String? {
            package[key]?.stringValue ?? (package[key]?["workspace"] == nil ? nil : workspace?.package?[key]?.stringValue)
        }
        let directory = (path as NSString).deletingLastPathComponent
        let library = document["lib"]
        let features = document["features"]?.tableValue ?? [:]
        return CargoPackage(
            id: path, name: name, version: field("version"), edition: field("edition"),
            rustVersion: field("rust-version"), license: field("license"),
            dependencies: dependencies(in: document, directory: directory, workspace: workspace),
            features: features.mapValues { ($0.arrayValue ?? []).compactMap(\.stringValue) },
            declaredTargets: targets(in: document, package: name, directory: directory),
            libraryName: library?["name"]?.stringValue
        )
    }

    private static func targets(in document: TOMLValue, package: String, directory: String) -> [CargoTarget] {
        func target(_ kind: CargoTarget.Kind, _ value: TOMLValue, name: String? = nil) -> CargoTarget? {
            guard let name = value["name"]?.stringValue ?? name, let path = value["path"]?.stringValue else { return nil }
            return CargoTarget(kind: kind, name: name, path: WorkspacePath.joining(directory, path))
        }
        let library = document["lib"].flatMap { target(.library, $0, name: package) }
        let lists: [(CargoTarget.Kind, String)] = [
            (.binary, "bin"), (.example, "example"), (.test, "test"), (.benchmark, "bench"),
        ]
        let script = document[path: "package", "build"]?.stringValue.map {
            CargoTarget(kind: .buildScript, name: "build", path: WorkspacePath.joining(directory, $0))
        }
        return [library, script].compactMap { $0 } + lists.flatMap { kind, key in
            (document[key]?.arrayValue ?? []).compactMap { target(kind, $0) }
        }
    }

    // MARK: - Dependencies

    private static func dependencies(
        in document: TOMLValue, directory: String, workspace: Workspace?
    ) -> [CargoDependency] {
        let kinds: [(CargoDependency.Kind, [String])] = [
            (.normal, ["dependencies"]), (.development, ["dev-dependencies", "dev_dependencies"]),
            (.build, ["build-dependencies", "build_dependencies"]),
        ]
        func read(_ table: TOMLValue, target: String?) -> [CargoDependency] {
            kinds.flatMap { kind, keys in
                keys.compactMap { table[$0]?.tableValue }.flatMap { $0 }.sorted { $0.key < $1.key }.map { name, value in
                    dependency(name, value, kind: kind, target: target, directory: directory, workspace: workspace)
                }
            }
        }
        let limited = (document["target"]?.tableValue ?? [:]).sorted { $0.key < $1.key }
        return read(document, target: nil) + limited.flatMap { read($0.value, target: $0.key) }
    }

    private static func dependency(
        _ name: String, _ value: TOMLValue, kind: CargoDependency.Kind, target: String?, directory: String,
        workspace: Workspace?
    ) -> CargoDependency {
        // An inherited dependency is written in the workspace's manifest, and its path starts from there.
        let isInherited = value["workspace"] != nil
        let source = isInherited ? workspace?.dependencies?[name] ?? value : value
        let base = isInherited ? workspace?.directory ?? directory : directory
        let isOptional = value["optional"] == .bool(true)
        let package = source["package"]?.stringValue ?? name
        return CargoDependency(
            name: CargoPackage.crateName(of: name), package: package,
            requirement: source.stringValue ?? source["version"]?.stringValue, kind: kind, target: target,
            directory: source["path"]?.stringValue.map { WorkspacePath.joining(base, $0) } ?? workspace?.patches[package],
            git: source["git"]?.stringValue, isOptional: isOptional
        )
    }

    // MARK: - Lock files and toolchains

    static func lockFile(_ text: String, at path: String) -> CargoLockFile {
        let document = TOMLDocument.parse(text)
        // Until version 2, checksums were listed on their own: `"checksum serde 1.0.0 (registry+...)" = "..."`.
        let listed = document["metadata"]?.tableValue ?? [:]
        let crates = (document["package"]?.arrayValue ?? []).compactMap { entry -> CargoLockedCrate? in
            guard let name = entry["name"]?.stringValue, let version = entry["version"]?.stringValue else { return nil }
            let source = entry["source"]?.stringValue
            return CargoLockedCrate(
                name: name, version: version, source: source.map(self.source) ?? .local,
                checksum: entry["checksum"]?.stringValue
                    ?? source.flatMap { listed["checksum \(name) \(version) (\($0))"]?.stringValue },
                dependencies: (entry["dependencies"]?.arrayValue ?? []).compactMap(\.stringValue)
            )
        }
        return CargoLockFile(path: path, crates: crates)
    }

    private static func source(_ text: String) -> CargoLockedCrate.Source {
        let isCratesIO = text == "registry+https://github.com/rust-lang/crates.io-index"
            || text == "sparse+https://index.crates.io/"
        return isCratesIO ? .cratesIO : .other(text)
    }

    /// The channel in `rust-toolchain.toml`, or in the older `rust-toolchain`, which can hold nothing else.
    static func toolchain(_ text: String) -> String? {
        if let channel = TOMLDocument.parse(text)["toolchain"]?["channel"]?.stringValue { return channel }
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty || line.contains("\n") || line.contains("[") ? nil : line
    }
}
