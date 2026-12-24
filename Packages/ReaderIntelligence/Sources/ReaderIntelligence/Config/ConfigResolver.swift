import Foundation

/// Follows names in configuration files: to where the file, or one beside it, declares them, and to the files of the
/// workspace that they are paths to.
struct ConfigResolver: SymbolResolver {
    /// What a folder is opened at, since a path to a folder means the file in it that says what to do.
    private static let folderFiles = [
        "Dockerfile", "Containerfile", "action.yml", "action.yaml", "compose.yaml", "compose.yml", "docker-compose.yml",
        "docker-compose.yaml", "kustomization.yaml", "kustomization.yml", "Chart.yaml", "Cargo.toml", "pyproject.toml", "go.mod",
        "package.json", "mix.exs", "README.md",
    ]

    let table: SymbolTable
    let files: WorkspaceFiles

    func covers(_ language: LanguageID) -> Bool { ConfigLanguageProvider.languages.contains(language) }

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution {
        if reference.kind == .resourceLiteral { return self.file(named: reference.name, from: file) }
        guard let scope = reference.qualifier.flatMap(ConfigScope.init) else { return .unresolved("This name leads nowhere.") }
        if scope.isNearest {
            let found = file.declarations.last { $0.name == reference.name && $0.range.offset < reference.range.offset }
            return found.map { ReferenceResolution([$0], ambiguity: "") }
                ?? .unresolved("'\(reference.name)' is not declared before this line.")
        }
        guard let other = scope.file else { return declaration(of: reference.name, in: scope.owner, from: file) }
        guard let path = path(to: other, from: file.filePath), let target = table.files[path] else {
            return .unresolved("The file '\(other)' that should declare '\(reference.name)' is not in this workspace.")
        }
        return declaration(of: reference.name, in: scope.owner, from: target)
    }

    /// Looks in the file first. Compose merges files of one folder, so those come next.
    private func declaration(of name: String, in owner: String?, from file: FileIndexSnapshot) -> ReferenceResolution {
        func matches(in file: FileIndexSnapshot) -> [SymbolDeclaration] {
            file.declarations.filter { $0.name == name && $0.enclosingSymbol == owner }
        }
        let folder = (file.filePath as NSString).deletingLastPathComponent
        var found = matches(in: file)
        if found.isEmpty, owner != nil {
            found = table.files(in: file.language).filter {
                $0.filePath != file.filePath && ($0.filePath as NSString).deletingLastPathComponent == folder
            }.flatMap(matches)
        }
        guard !found.isEmpty else {
            return .unresolved("No '\(name)' is declared\(owner.map { " under '\($0)'" } ?? "") in this file or one beside it.")
        }
        return ReferenceResolution(found, ambiguity: "Several files declare '\(name)'.")
    }

    // MARK: - Files

    private func file(named name: String, from file: FileIndexSnapshot) -> ReferenceResolution {
        if file.language == .unitFile, UnitFileReader.isUnit(name) { return unit(named: name, from: file) }
        guard let path = path(to: name, from: file.filePath) else {
            let isFolder = candidates(for: name, from: file.filePath).contains(where: files.isFolder)
            return .unresolved(isFolder
                ? "'\(name)' is a folder. Its files are in the sidebar."
                : "The app shows no file for '\(name)' in this workspace.")
        }
        return ReferenceResolution(outcome: .resolved(NavigationTarget(file: path)))
    }

    /// Tools read paths from the file's own folder or from where they are started, which is usually a folder around it.
    private func candidates(for name: String, from file: String) -> [String] {
        WorkspacePath.ancestors(of: file).map { WorkspacePath.joining($0, name) }
    }

    private func path(to name: String, from file: String) -> String? {
        let candidates = candidates(for: name, from: file)
        // A file that names itself means another one.
        if let path = candidates.first(where: { files.contains($0) && $0 != file }) { return path }
        return candidates.lazy.filter(files.isFolder).compactMap { folder in
            Self.folderFiles.map { WorkspacePath.joining(folder, $0) }.first { files.contains($0) && $0 != file }
        }.first
    }

    /// Units are installed into one folder, so a unit is known by its name wherever it is in the project.
    private func unit(named name: String, from file: FileIndexSnapshot) -> ReferenceResolution {
        for name in UnitFileReader.files(defining: name) {
            let found = files.named(name)
            if found.isEmpty { continue }
            let folder = (file.filePath as NSString).deletingLastPathComponent
            let near = found.filter { ($0 as NSString).deletingLastPathComponent == folder }
            let targets = (near.isEmpty ? found : near).map { NavigationTarget(file: $0) }
            return ReferenceResolution(outcome: targets.count == 1
                ? .resolved(targets[0]) : .ambiguous(targets, reason: "Several files define '\(name)'."))
        }
        return .unresolved("No unit in this workspace defines '\(name)'. The system may provide it.")
    }

    // MARK: - Hierarchies

    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] { [] }
    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] { [] }
    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? { nil }
}

/// The files that a workspace shows, for resolvers that follow a path to a file they do not index.
struct WorkspaceFiles: Sendable {
    private let paths: Set<String>
    private let folders: Set<String>
    private let byName: [String: [String]]

    init(_ paths: [String] = []) {
        self.paths = Set(paths)
        byName = Dictionary(grouping: paths) { ($0 as NSString).lastPathComponent }
        folders = Set(paths.map { ($0 as NSString).deletingLastPathComponent }).reduce(into: []) { folders, folder in
            var folder = folder
            while folders.insert(folder).inserted, !folder.isEmpty { folder = (folder as NSString).deletingLastPathComponent }
        }
    }

    func contains(_ path: String) -> Bool { paths.contains(path) }
    func isFolder(_ path: String) -> Bool { folders.contains(path) }
    func named(_ name: String) -> [String] { byName[name] ?? [] }
}

extension NavigationTarget {
    /// The top of a file.
    init(file path: String) {
        self.init(
            id: "file:\(path)", title: (path as NSString).lastPathComponent, subtitle: path, filePath: path, offset: 0, line: 1,
            symbolKind: .resource, destinationKind: .source(at: path)
        )
    }
}
