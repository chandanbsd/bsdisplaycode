import Foundation

/// A module that a `go.mod` requires.
public struct GoRequirement: Hashable, Sendable, Identifiable {
    public var id: String { path }
    public let path: String
    public let version: String
    /// Whether it is there only because other modules need it.
    public let isIndirect: Bool
}

/// The published module that provides a package.
struct GoRelease: Hashable, Sendable {
    /// The path that code imports it by, which a `replace` line can point at another module.
    let importPath: String
    let path: String
    let version: String
    /// The `h1` checksum in a `go.sum`, when one lists it.
    let checksum: String?
    /// The folder that stands for it instead.
    let replacedBy: String?
}

/// A `replace` line: another module, or a folder, that stands for a required one.
struct GoReplacement: Hashable, Sendable {
    let path: String
    /// The version it applies to. `nil` for every version.
    let version: String?
    /// A module path, or a folder relative to the file.
    let target: String
    let targetVersion: String?

    var isFolder: Bool { target.hasPrefix("./") || target.hasPrefix("../") || target.hasPrefix("/") || target == "." }
}

/// A `go.mod`, read as text.
public struct GoModule: Hashable, Sendable, Identifiable {
    /// The file's path in the workspace.
    public let id: String
    public let path: String
    /// The oldest Go version it supports, from its `go` line.
    public let goVersion: String?
    /// The release its `toolchain` line asks for, such as `go1.22.3`.
    public let toolchain: String?
    public let requirements: [GoRequirement]
    let replacements: [GoReplacement]

    public var directory: String { (id as NSString).deletingLastPathComponent }
    public var directRequirements: [GoRequirement] { requirements.filter { !$0.isIndirect } }
}

/// A `go.work`, which builds several modules together.
public struct GoWorkspaceFile: Hashable, Sendable, Identifiable {
    public let id: String
    public let goVersion: String?
    public let toolchain: String?
    /// The folders of its modules, relative to the workspace.
    public let folders: [String]
    let replacements: [GoReplacement]

    var directory: String { (id as NSString).deletingLastPathComponent }
}

enum GoModuleParser {
    /// One directive with its arguments. Lines in a block get the block's directive.
    private struct Line {
        let directive: String
        let arguments: [String]
        let comment: String
    }

    static func module(_ text: String, at path: String) -> GoModule? {
        let lines = lines(of: text)
        guard let name = lines.first(where: { $0.directive == "module" })?.arguments.first else { return nil }
        return GoModule(
            id: path, path: name, goVersion: value("go", in: lines), toolchain: value("toolchain", in: lines),
            requirements: lines.filter { $0.directive == "require" && $0.arguments.count == 2 }.map {
                GoRequirement(path: $0.arguments[0], version: $0.arguments[1], isIndirect: $0.comment.hasPrefix("indirect"))
            },
            replacements: replacements(in: lines)
        )
    }

    static func workspaceFile(_ text: String, at path: String) -> GoWorkspaceFile {
        let lines = lines(of: text)
        let directory = (path as NSString).deletingLastPathComponent
        return GoWorkspaceFile(
            id: path, goVersion: value("go", in: lines), toolchain: value("toolchain", in: lines),
            folders: lines.filter { $0.directive == "use" }.compactMap { $0.arguments.first }
                .map { WorkspacePath.joining(directory, $0) },
            replacements: replacements(in: lines)
        )
    }

    /// The checksums in a `go.sum`, by `path version`. Those of `go.mod` files alone are left out.
    static func checksums(_ text: String) -> [String: String] {
        text.split(whereSeparator: \.isNewline).reduce(into: [:]) { sums, line in
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count == 3, !parts[1].hasSuffix("/go.mod"), parts[2].hasPrefix("h1:") else { return }
            sums["\(parts[0]) \(parts[1])"] = parts[2]
        }
    }

    private static func value(_ directive: String, in lines: [Line]) -> String? {
        lines.first { $0.directive == directive }?.arguments.first
    }

    private static func replacements(in lines: [Line]) -> [GoReplacement] {
        lines.filter { $0.directive == "replace" }.compactMap { line in
            guard let arrow = line.arguments.firstIndex(of: "=>"), arrow > 0, arrow + 1 < line.arguments.count else { return nil }
            return GoReplacement(
                path: line.arguments[0], version: arrow > 1 ? line.arguments[1] : nil, target: line.arguments[arrow + 1],
                targetVersion: line.arguments.count > arrow + 2 ? line.arguments[arrow + 2] : nil
            )
        }
    }

    private static func lines(of text: String) -> [Line] {
        var lines: [Line] = []
        var block: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.components(separatedBy: "//")
            // A module path has no `//`, so the first one starts a comment.
            let comment = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
            var words = parts[0].split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\"`")) }
            guard !words.isEmpty else { continue }
            if words == [")"] {
                block = nil
            } else if words.count == 2, words[1] == "(" {
                block = words[0]
            } else if let block {
                lines.append(Line(directive: block, arguments: words, comment: comment))
            } else {
                let directive = words.removeFirst()
                lines.append(Line(directive: directive, arguments: words, comment: comment))
            }
        }
        return lines
    }
}

/// Versions of Go modules, such as `v1.2.3` and `v0.0.0-20230225012048-214862532bf5`.
enum GoVersion {
    /// Whether `first` comes before `second`. A pre-release comes before its release.
    static func isLower(_ first: String, _ second: String) -> Bool {
        let (left, right) = (parts(first), parts(second))
        if left.numbers != right.numbers { return left.numbers.lexicographicallyPrecedes(right.numbers) }
        if left.suffix.isEmpty || right.suffix.isEmpty { return !left.suffix.isEmpty && right.suffix.isEmpty }
        return left.suffix.compare(right.suffix, options: .numeric) == .orderedAscending
    }

    private static func parts(_ version: String) -> (numbers: [Int], suffix: String) {
        let text = version.drop { $0 == "v" }.prefix { $0 != "+" }
        let release = text.prefix { $0 != "-" }
        return (release.split(separator: ".").map { Int($0) ?? 0 }, String(text.dropFirst(release.count)))
    }
}
