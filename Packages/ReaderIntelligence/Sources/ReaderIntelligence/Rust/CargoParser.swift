import Foundation

/// Reads Cargo's files as data. A build script is source like any other and is never run.
enum CargoParser {
    /// What a workspace manifest offers its members.
    private struct Workspace {
        let directory: String
        let package: TOMLValue?
        let dependencies: TOMLValue?
    }

    /// Where a manifest says that a crate comes from, when that is not crates.io.
    private struct Source {
        let directory: String?
        let other: String?

        /// - Parameter folder: Where the manifest is, which a `path` starts from.
        init?(_ value: TOMLValue, in folder: String) {
            let registry = value["registry"]?.stringValue.flatMap { $0 == "crates-io" ? nil : "the registry '\($0)'" }
            directory = value["path"]?.stringValue.map { WorkspacePath.joining(folder, $0) }
            other = value["git"]?.stringValue ?? value["registry-index"]?.stringValue ?? registry
            if directory == nil, other == nil { return nil }
        }
    }

    /// The names that `[patch]` has for crates.io.
    private static let cratesIO = ["crates-io", "https://github.com/rust-lang/crates.io-index"]

    /// - Parameter manifests: The text of each `Cargo.toml`, by path.
    static func packages(in manifests: [String: String]) -> [CargoPackage] {
        let documents = manifests.mapValues { TOMLValue.table(TOMLDocument.parse($0)) }
        let workspaces = documents.compactMap { path, document in
            document["workspace"].map {
                Workspace(
                    directory: (path as NSString).deletingLastPathComponent, package: $0["package"],
                    dependencies: $0["dependencies"]
                )
            }
        }
        let patches = documents.map { path, document in
            let directory = (path as NSString).deletingLastPathComponent
            return (directory: directory, sources: self.patches(in: document, directory: directory))
        }
        return documents.sorted { $0.key < $1.key }.compactMap { path, document in
            let directory = (path as NSString).deletingLastPathComponent
            let workspace = workspaces.filter { WorkspacePath.contains(directory, in: $0.directory) }
                .max { $0.directory.count < $1.directory.count }
            let patched = patches.filter { WorkspacePath.contains(directory, in: $0.directory) }
                .sorted { $0.directory.count < $1.directory.count }
                .reduce(into: [:]) { $0.merge($1.sources) { outer, _ in outer } }
            return package(document, at: path, in: workspace, patches: patched)
        }
    }

    /// What `[patch]` puts in place of crates from crates.io, by the crate's name there.
    private static func patches(in document: TOMLValue, directory: String) -> [String: Source] {
        let tables = cratesIO.compactMap { document[path: "patch", $0]?.tableValue }
        return tables.flatMap { $0 }.reduce(into: [:]) { patches, entry in
            patches[entry.value["package"]?.stringValue ?? entry.key] = Source(entry.value, in: directory)
        }
    }

    private static func package(
        _ document: TOMLValue, at path: String, in workspace: Workspace?, patches: [String: Source]
    ) -> CargoPackage? {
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
            dependencies: dependencies(in: document, directory: directory, workspace: workspace, patches: patches),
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
        in document: TOMLValue, directory: String, workspace: Workspace?, patches: [String: Source]
    ) -> [CargoDependency] {
        let kinds: [(CargoDependency.Kind, [String])] = [
            (.normal, ["dependencies"]), (.development, ["dev-dependencies", "dev_dependencies"]),
            (.build, ["build-dependencies", "build_dependencies"]),
        ]
        func read(_ table: TOMLValue, target: String?) -> [CargoDependency] {
            kinds.flatMap { kind, keys in
                keys.compactMap { table[$0]?.tableValue }.flatMap { $0 }.sorted { $0.key < $1.key }.map { name, value in
                    dependency(
                        name, value, kind: kind, target: target, directory: directory, workspace: workspace,
                        patches: patches
                    )
                }
            }
        }
        let limited = (document["target"]?.tableValue ?? [:]).sorted { $0.key < $1.key }
        return read(document, target: nil) + limited.flatMap { read($0.value, target: $0.key) }
    }

    private static func dependency(
        _ name: String, _ value: TOMLValue, kind: CargoDependency.Kind, target: String?, directory: String,
        workspace: Workspace?, patches: [String: Source]
    ) -> CargoDependency {
        // An inherited dependency is written in the workspace's manifest, and its path starts from there.
        let isInherited = value["workspace"] != nil
        let declared = isInherited ? workspace?.dependencies?[name] ?? value : value
        let base = isInherited ? workspace?.directory ?? directory : directory
        let isOptional = value["optional"] == .bool(true)
        let package = declared["package"]?.stringValue ?? name
        let source = Source(declared, in: base) ?? patches[package]
        return CargoDependency(
            name: CargoPackage.crateName(of: name), package: package,
            requirement: declared.stringValue ?? declared["version"]?.stringValue, kind: kind, target: target,
            directory: source?.directory, otherSource: source?.other, isOptional: isOptional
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
