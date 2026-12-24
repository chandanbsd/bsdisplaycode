import Foundation

// Questions about a library's own source, which is indexed apart from the workspace.
extension RustResolver {
    /// What a full path such as `serde::de::Deserialize` leads to in this library.
    ///
    /// - Parameter crate: The crate to start in when the library has several, as the standard library does.
    func entities(inLibrary path: [String], crate name: String?) -> [Entity] {
        guard let index = graph.crates.firstIndex(where: { $0.isLibrary && (name == nil || $0.name == name) }) else { return [] }
        let root = graph.crates[index].root
        guard path.count > 1 else { return [.module(root)] }
        // `std::primitive::str::len` stands for a member of a type that no module declares.
        if name != nil, path.count > 2, path[1] == "primitive" {
            return path.count > 3 ? primitiveMembers(named: path[3], of: path[2]) : []
        }
        let site = Site(file: table.files[graph.modules[root].file] ?? emptyFile, scope: "", offset: 0)
        return entities(at: ["crate"] + path.dropFirst(), .any, from: site, depth: 0)
    }

    private var emptyFile: FileIndexSnapshot { FileIndexSnapshot(filePath: "", language: .rust, contentHash: "") }

    /// Members that `impl str { ... }` and `impl<T> [T] { ... }` declare.
    private func primitiveMembers(named name: String, of type: String) -> [Entity] {
        table.declarations[name].filter { declaration in
            guard declaration.kind == .method || declaration.kind == .property,
                  let block = block(around: declaration), block.trait == nil else { return false }
            return type == "slice" ? block.target.hasPrefix("[") : block.target == type
        }
        .map(Entity.declaration)
    }

    /// The crates whose names this library offers as its own with `pub use`.
    func offeredCrates() -> [String] {
        guard let package = graph.packages.first else { return [] }
        let names = Set(table.files(in: .rust).flatMap { $0.rust?.uses ?? [] }.filter(\.isPublic).compactMap { use in
            use.path.first { !$0.isEmpty }
        })
        return package.mainDependencies.filter { names.contains($0.name) }.map(\.package).sorted()
    }
}
