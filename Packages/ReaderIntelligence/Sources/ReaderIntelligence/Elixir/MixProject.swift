import Foundation

/// A dependency that a `mix.exs` declares.
public struct MixDependency: Hashable, Sendable, Identifiable {
    public enum Source: Hashable, Sendable {
        case hex
        /// A folder relative to the workspace, or another project of the umbrella.
        case path(String)
        case umbrella
        /// A Git repository, by its address.
        case git(String)
    }

    public var id: String { name }
    /// The name of the application, such as `phoenix_live_view`.
    public let name: String
    /// The package on Hex, when it has another name.
    public let package: String
    public let requirement: String?
    public let source: Source
    /// The environments that it is limited to, such as `dev` and `test`.
    public let environments: [String]

    /// The only version that the requirement allows.
    var exactVersion: String? {
        requirement.flatMap(Self.exact.firstCapture)
    }

    private static let exact = TextPattern(#"^\s*(?:==\s*)?(\d+\.\d+\.\d+[0-9A-Za-z.+-]*)\s*$"#)
}

/// A `mix.exs`, read as text. It is a program, and what it computes is not known.
public struct MixProject: Hashable, Sendable, Identifiable {
    /// The file's path in the workspace.
    public let id: String
    public let app: String?
    public let version: String?
    /// The Elixir versions that it supports, such as `~> 1.14`.
    public let elixir: String?
    /// The folder with the projects of an umbrella, relative to this one.
    public let appsPath: String?
    /// The module that the application starts with.
    public let startModule: String?
    public let dependencies: [MixDependency]

    public var directory: String { (id as NSString).deletingLastPathComponent }
    public var name: String {
        app ?? (directory.isEmpty ? "mix.exs" : (directory as NSString).lastPathComponent)
    }
}

/// A package that a `mix.lock` fixes.
struct MixLockedPackage: Hashable, Sendable {
    let app: String
    let package: String
    let version: String
    /// The checksums of the package's contents and of its archive, in small letters.
    let innerChecksum: String?
    let outerChecksum: String?
    /// `hexpm`, or the name of a private repository.
    let repository: String
}

public struct MixLockFile: Hashable, Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    let packages: [MixLockedPackage]
    /// The applications that come from Git, which Hex does not have.
    let gitApps: Set<String>
    public var count: Int { packages.count + gitApps.count }
}

enum MixParser {
    static func project(_ text: String, at path: String) -> MixProject? {
        let list = ElixirTokens(ElixirLexer.tokenize(text).filter { $0.kind != .comment })
        guard (0..<list.count).contains(where: { list.kind($0) == .key && ["app", "apps_path"].contains(list.text($0)) }) else { return nil }
        /// The value after a key, following a module attribute such as `@version`.
        func value(_ key: String, _ kind: ElixirToken.Kind) -> String? {
            for index in 0..<list.count where list.kind(index) == .key && list.text(index) == key {
                var position = index + 1
                if list.kind(position) == .attribute {
                    let name = list.text(position)
                    guard let set = (0..<list.count).first(where: { list.text($0) == name && list.kind($0 + 1) == .string }) else { continue }
                    position = set + 1
                }
                if list.kind(position) == kind { return list[position].contents }
            }
            return nil
        }
        let start = (0..<list.count).first { index in
            list.kind(index) == .key && list.text(index) == "mod" && list.isAt(index + 1, "{") && list.kind(index + 2) == .alias
        }
        return MixProject(
            id: path, app: value("app", .atom), version: value("version", .string), elixir: value("elixir", .string),
            appsPath: value("apps_path", .string), startModule: start.map { list.text($0 + 2) },
            dependencies: dependencies(in: list, directory: (path as NSString).deletingLastPathComponent)
        )
    }

    /// The tuples in every function called `deps`, or in the list after `deps:`.
    private static func dependencies(in list: ElixirTokens, directory: String) -> [MixDependency] {
        var found: [MixDependency] = []
        for index in 0..<list.count where list.text(index) == "deps" {
            let limit: Range<Int>
            if list.kind(index) == .key, list.isAt(index + 1, "[") {
                limit = index + 2..<list.close(of: index + 1, limit: list.count)
            } else if list.kind(index) == .identifier, ["def", "defp"].contains(list.text(index - 1)) {
                guard let block = (index..<min(index + 12, list.count)).first(where: { list.isAt($0, "do") || list.kind($0) == .key && list.text($0) == "do" })
                else { continue }
                limit = list.isAt(block, "do") ? block + 1..<max(block + 1, list.close(of: block, limit: list.count))
                    : block + 1..<(list.firstIndex(in: block + 1..<list.count, where: list.isLineEnd) ?? list.count)
            } else {
                continue
            }
            var position = limit.lowerBound
            while position < limit.upperBound {
                if list.isAt(position, "{"), list.kind(position + 1) == .atom {
                    let end = list.close(of: position, limit: limit.upperBound)
                    if let dependency = dependency(in: position + 1..<max(position + 1, end), of: list, directory: directory) { found.append(dependency) }
                    position = end
                }
                position += 1
            }
        }
        var names: Set<String> = []
        return found.filter { names.insert($0.name).inserted }
    }

    private static func dependency(in range: Range<Int>, of list: ElixirTokens, directory: String) -> MixDependency? {
        let parts = list.arguments(range)
        guard let first = parts.first, first.count == 1 else { return nil }
        let name = list.text(first.lowerBound)
        func option(_ key: String) -> Range<Int>? {
            range.first { list.kind($0) == .key && list.text($0) == key }.map { start in
                start + 1..<(list.firstIndex(in: start + 1..<range.upperBound) { list.isAt($0, ",") } ?? range.upperBound)
            }
        }
        func string(_ key: String) -> String? {
            option(key).flatMap { $0.count == 1 && list.kind($0.lowerBound) == .string ? list[$0.lowerBound].contents : nil }
        }
        let source: MixDependency.Source = if option("in_umbrella") != nil {
            .umbrella
        } else if let path = string("path") {
            .path(WorkspacePath.joining(directory, path))
        } else if let address = string("git") ?? string("github").map({ "https://github.com/\($0)" }) ?? string("gitlab").map({ "https://gitlab.com/\($0)" }) {
            .git(address)
        } else {
            .hex
        }
        let second = parts.dropFirst().first.flatMap { $0.count == 1 && list.kind($0.lowerBound) == .string ? list[$0.lowerBound].contents : nil }
        let package = option("hex").flatMap { $0.first { list.kind($0) == .atom || list.kind($0) == .string } }.map { list[$0].contents }
        return MixDependency(
            name: name, package: package ?? name, requirement: second, source: source,
            environments: (option("only") ?? 0..<0).filter { list.kind($0) == .atom }.map(list.text)
        )
    }

    /// `"phoenix": {:hex, :phoenix, "1.7.14", "<inner>", [:mix], […], "hexpm", "<outer>"}`
    static func lockFile(_ text: String, at path: String) -> MixLockFile {
        let list = ElixirTokens(ElixirLexer.tokenize(text).filter { $0.kind != .comment })
        var packages: [MixLockedPackage] = []
        var gitApps: Set<String> = []
        for index in 0..<list.count where list.kind(index) == .key && list.isAt(index + 1, "{") {
            let parts = list.arguments(index + 2..<max(index + 2, list.close(of: index + 1, limit: list.count)))
            let values = parts.map { $0.count == 1 ? list[$0.lowerBound].contents : "" }
            if values.first == "git" { gitApps.insert(list.text(index)) }
            guard values.first == "hex", values.count >= 4 else { continue }
            func checksum(_ index: Int) -> String? {
                values.indices.contains(index) && values[index].count == 64 ? values[index].lowercased() : nil
            }
            packages.append(MixLockedPackage(
                app: list.text(index), package: values[1], version: values[2], innerChecksum: checksum(3), outerChecksum: checksum(7),
                repository: values.count > 6 ? values[6] : "hexpm"
            ))
        }
        return MixLockFile(path: path, packages: packages, gitApps: gitApps)
    }
}
