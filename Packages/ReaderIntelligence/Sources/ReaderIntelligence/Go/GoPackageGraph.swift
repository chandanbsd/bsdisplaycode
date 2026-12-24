import Foundation

/// The packages of a workspace: the Go files that share a folder and a package name, and the import path that
/// `go.mod`, `go.work` and `vendor` give each of them.
struct GoPackageGraph: Sendable {
    struct Package: Sendable {
        let directory: String
        let name: String
        fileprivate(set) var files: [String] = []
    }

    private(set) var packages: [Package] = []
    let modules: [GoModule]
    let workspaceFiles: [GoWorkspaceFile]
    private var packageByFile: [String: Int] = [:]
    /// The package of each folder that others can import. Tests in a package of their own are left out.
    private var packageByDirectory: [String: Int] = [:]

    init(modules: [GoModule] = [], workspaceFiles: [GoWorkspaceFile] = [], table: SymbolTable) {
        self.modules = modules
        self.workspaceFiles = workspaceFiles
        var indexes: [String: Int] = [:]
        for file in table.files(in: .go).sorted(by: { $0.filePath < $1.filePath }) {
            let directory = (file.filePath as NSString).deletingLastPathComponent
            let name = file.go?.package ?? ""
            let key = "\(directory)\n\(name)"
            let index = indexes[key] ?? packages.count
            if index == packages.count { packages.append(Package(directory: directory, name: name)) }
            indexes[key] = index
            packages[index].files.append(file.filePath)
            packageByFile[file.filePath] = index
        }
        for (index, package) in packages.enumerated() where !package.name.hasSuffix("_test") {
            let known = packageByDirectory[package.directory].map { packages[$0] }
            if known.map({ Self.isPreferred(package, to: $0) }) ?? true { packageByDirectory[package.directory] = index }
        }
    }

    /// A folder can hold a generator with `package main` that no build includes, beside the package others import.
    private static func isPreferred(_ package: Package, to other: Package) -> Bool {
        if (package.name == "main") != (other.name == "main") { return other.name == "main" }
        return package.files.count > other.files.count
    }

    func package(of file: String) -> Int? { packageByFile[file] }

    func package(inDirectory directory: String) -> Int? { packageByDirectory[directory] }

    /// The module whose folder holds a file.
    func module(of file: String) -> GoModule? {
        WorkspacePath.ancestors(of: file).lazy.compactMap { folder in modules.first { $0.directory == folder } }.first
    }

    /// The `go.work` that builds a module, if one lists it.
    func workspaceFile(of module: GoModule) -> GoWorkspaceFile? {
        workspaceFiles.first { $0.folders.contains(module.directory) }
    }

    /// The package that an import leads to in this workspace, or `nil` when it is outside.
    func package(imported path: String, from file: String) -> Int? {
        for folder in WorkspacePath.ancestors(of: file) {
            if let package = packageByDirectory[WorkspacePath.joining(folder, "vendor/\(path)")] { return package }
        }
        guard let module = module(of: file) else { return looseImport(path) }
        for (prefix, directory) in localModules(from: module) {
            if let package = package(path, below: prefix, in: directory) { return package }
        }
        return nil
    }

    /// The package with an import path, in a module of the workspace or in any `vendor` folder.
    func package(importedAnywhereAs path: String) -> Int? {
        let vendored = packageByDirectory.first { $0.key == "vendor/\(path)" || $0.key.hasSuffix("/vendor/\(path)") }?.value
        return vendored ?? modules.sorted { $0.path.count > $1.path.count }.lazy
            .compactMap { self.package(path, below: $0.path, in: $0.directory) }.first
    }

    private func package(_ path: String, below prefix: String, in directory: String) -> Int? {
        // The standard library's own module names its packages without a prefix.
        if prefix == "std" { return packageByDirectory[WorkspacePath.joining(directory, path)] }
        guard WorkspacePath.contains(path, in: prefix) else { return nil }
        return packageByDirectory[WorkspacePath.joining(directory, String(path.dropFirst(prefix.count)))]
    }

    /// The modules whose source here is what a build uses: the file's own, those that a `go.work` lists with it, and
    /// folders that `replace` names. Another module in the repository can have a different version.
    private func localModules(from module: GoModule) -> [(prefix: String, directory: String)] {
        var found = [(module.path, module.directory)]
        let workspace = workspaceFile(of: module)
        if let workspace {
            found += modules.filter { workspace.folders.contains($0.directory) }.map { ($0.path, $0.directory) }
        }
        let replacements = module.replacements.map { ($0, module.directory) }
            + (workspace.map { file in file.replacements.map { ($0, file.directory) } } ?? [])
        found += replacements.filter { $0.0.isFolder }.map { ($0.0.path, WorkspacePath.joining($0.1, $0.0.target)) }
        return found.sorted { $0.0.count > $1.0.count }
    }

    /// Without a `go.mod`, a folder whose path ends the import path is the only thing it can mean.
    private func looseImport(_ path: String) -> Int? {
        guard modules.isEmpty else { return nil }
        let matches = packageByDirectory.keys.filter { !$0.isEmpty && (path == $0 || path.hasSuffix("/\($0)")) }
        return matches.max { $0.count < $1.count }.flatMap { packageByDirectory[$0] }
    }
}

/// How an import is named in code when it has no alias.
enum GoImportName {
    /// Whether `name` can be the name of the package at `path`, which its files state and its path only suggests:
    /// `yaml` for `gopkg.in/yaml.v3`, `isatty` for `github.com/mattn/go-isatty`, `echo` for `.../echo/v4`.
    static func matches(_ name: String, path: String) -> Bool {
        var parts = path.split(separator: "/").map(String.init)
        if parts.count > 1, let last = parts.last, isMajorVersion(last) { parts.removeLast() }
        guard let last = parts.last else { return false }
        let base = last.replacingOccurrences(of: #"\.v\d+$"#, with: "", options: .regularExpression)
        if base == name { return true }
        let words = base.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init)
        return words.joined() == name || words.contains(name) || words.filter { $0 != "go" }.joined() == name
    }

    static func isMajorVersion(_ text: String) -> Bool {
        text.first == "v" && text.count > 1 && text.dropFirst().allSatisfy(\.isNumber)
    }
}
