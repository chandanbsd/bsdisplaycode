import Foundation

/// A file or folder in the sidebar.
struct FileNode: Identifiable {
    /// The path from the workspace's root.
    let id: String
    let name: String
    /// `nil` for a folder.
    let file: SourceFile?
    /// `nil` for a file.
    let children: [FileNode]?

    /// Arranges files into folders, folders first and each level by name.
    static func tree(of files: [SourceFile]) -> [FileNode] {
        nodes(for: files.map { ($0, $0.path.split(separator: "/")[...]) }, in: "")
    }

    private static func nodes(for files: [(file: SourceFile, rest: ArraySlice<Substring>)], in folder: String) -> [FileNode] {
        let leaves = files.filter { $0.rest.count == 1 }.map {
            FileNode(id: $0.file.path, name: $0.file.name, file: $0.file, children: nil)
        }
        let nested = files.filter { $0.rest.count > 1 }.map { (file: $0.file, rest: $0.rest) }
        let folders = Dictionary(grouping: nested) { String($0.rest.first ?? "") }.map { name, files in
            let path = folder.isEmpty ? name : "\(folder)/\(name)"
            return FileNode(
                id: path, name: name, file: nil, children: nodes(for: files.map { ($0.file, $0.rest.dropFirst()) }, in: path)
            )
        }
        return sorted(folders) + sorted(leaves)
    }

    private static func sorted(_ nodes: [FileNode]) -> [FileNode] {
        nodes.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
