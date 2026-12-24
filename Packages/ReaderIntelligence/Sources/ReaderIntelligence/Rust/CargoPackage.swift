import Foundation

/// A crate that a package depends on, as its manifest declares it.
public struct CargoDependency: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable {
        case normal
        case development
        case build
    }

    public var id: String { "\(kind.rawValue):\(target ?? ""):\(name)" }
    /// The key in the manifest, which is the crate's name in code.
    public let name: String
    /// The crate's name on crates.io, which `package = "..."` can make different.
    public let package: String
    /// The version requirement as written.
    public let requirement: String?
    public let kind: Kind
    /// The platform or `cfg` it is limited to.
    public let target: String?
    /// The crate's folder, which can be outside the workspace.
    public let directory: String?
    /// The Git repository or the registry it comes from, when that is not crates.io.
    public let otherSource: String?
    public let isOptional: Bool

    /// The version, when the requirement allows only one (`=1.2.3`).
    public var exactVersion: String? {
        guard let requirement, requirement.hasPrefix("="), !requirement.contains(",") else { return nil }
        let version = requirement.dropFirst().trimmingCharacters(in: .whitespaces)
        return version.split(separator: ".").count >= 3 ? version : nil
    }
}

/// Something Cargo builds from a package, with the file it starts from.
public struct CargoTarget: Hashable, Sendable, Identifiable {
    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case library
        case binary
        case example
        case test
        case benchmark
        case buildScript
    }

    public var id: String { path }
    public let kind: Kind
    public let name: String
    public let path: String

    /// The name in code, where a hyphen is an underscore.
    var crateName: String { CargoPackage.crateName(of: name) }
}

/// A `Cargo.toml` with a `[package]`, with what it inherits from its workspace filled in.
public struct CargoPackage: Hashable, Sendable, Identifiable {
    /// The manifest's path in the workspace.
    public let id: String
    public let name: String
    public let version: String?
    public let edition: String?
    /// The oldest Rust version it supports.
    public let rustVersion: String?
    public let license: String?
    public let dependencies: [CargoDependency]
    /// The features it defines, with what each one turns on.
    public let features: [String: [String]]
    /// Targets that the manifest names itself.
    let declaredTargets: [CargoTarget]
    /// The library's name in code when the manifest changes it.
    let libraryName: String?

    public var directory: String { (id as NSString).deletingLastPathComponent }
    public var mainDependencies: [CargoDependency] { dependencies.filter { $0.kind == .normal } }

    static func crateName(of name: String) -> String { name.replacingOccurrences(of: "-", with: "_") }

    func path(_ relative: String) -> String { directory.isEmpty ? relative : "\(directory)/\(relative)" }

    /// The manifest's own targets, and those Cargo finds by where their files are.
    public func targets(in files: Set<String>) -> [CargoTarget] {
        var targets = declaredTargets.filter { files.contains($0.path) }
        func add(_ kind: CargoTarget.Kind, _ name: String, _ path: String) {
            guard files.contains(path), !targets.contains(where: { $0.path == path }) else { return }
            targets.append(CargoTarget(kind: kind, name: name, path: path))
        }
        add(.library, libraryName ?? name, path("src/lib.rs"))
        add(.binary, name, path("src/main.rs"))
        add(.buildScript, "build", path("build.rs"))
        let folders: [(CargoTarget.Kind, String)] = [
            (.binary, "src/bin"), (.example, "examples"), (.test, "tests"), (.benchmark, "benches"),
        ]
        for (kind, folder) in folders {
            let prefix = path(folder) + "/"
            for file in files.filter({ $0.hasPrefix(prefix) && $0.hasSuffix(".rs") }).sorted() {
                let parts = file.dropFirst(prefix.count).split(separator: "/").map(String.init)
                if parts.count == 1 { add(kind, String(parts[0].dropLast(3)), file) }
                if parts.count == 2, parts[1] == "main.rs" { add(kind, parts[0], file) }
            }
        }
        return targets
    }
}

/// One crate in a `Cargo.lock`.
public struct CargoLockedCrate: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case cratesIO
        /// Another registry, a Git repository or anything else this reader does not download from.
        case other(String)
        /// A crate of the workspace.
        case local
    }

    public let name: String
    public let version: String
    public let source: Source
    /// The SHA-256 of the published archive.
    public let checksum: String?
    /// The crates it uses, each as `name` or, when the lock file has several versions of it, `name version`.
    let dependencies: [String]
}

public struct CargoLockFile: Hashable, Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    public let crates: [CargoLockedCrate]

    var directory: String { (path as NSString).deletingLastPathComponent }
}
