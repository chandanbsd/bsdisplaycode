import Foundation

/// What the Lua files of a workspace offer each other: modules by the names they are required by, global variables and
/// annotated classes.
struct LuaModuleGraph: Sendable {
    struct Place<Value: Sendable>: Sendable {
        let file: String
        let value: Value
    }

    /// The paths of Lua files by their last part, such as `init.lua`.
    private var pathsByName: [String: [String]] = [:]
    /// The files that rockspecs give the names of modules.
    private let modules: [String: String]
    /// The fields of global tables, by the same keys as in `LuaFileFacts.members`.
    private(set) var globals: [String: [Place<LuaFileFacts.Member>]] = [:]
    private(set) var classes: [String: [Place<LuaFileFacts.Class>]] = [:]

    init(table: SymbolTable, modules: [String: String]) {
        self.modules = modules
        for file in table.files(in: .lua).sorted(by: { $0.filePath < $1.filePath }) {
            pathsByName[(file.filePath as NSString).lastPathComponent, default: []].append(file.filePath)
            guard let facts = file.lua else { continue }
            for (key, members) in facts.members where key.hasPrefix("G") {
                globals[key, default: []] += members.map { Place(file: file.filePath, value: $0) }
            }
            for found in facts.classes { classes[found.name, default: []].append(Place(file: file.filePath, value: found)) }
        }
    }

    /// The files that `require(name)` can load. Lua looks in folders that are set when a program runs, so any folder can
    /// be the one that a name starts in. The one nearest to the file that asks counts.
    func files(ofModule name: String, from file: String) -> [String] {
        if let path = modules[name], pathsByName[(path as NSString).lastPathComponent]?.contains(path) == true { return [path] }
        if name.hasPrefix("...") {
            // `...` is the name that this file was required by.
            var base = (file as NSString).deletingPathExtension
            if (base as NSString).lastPathComponent == "init" { base = (base as NSString).deletingLastPathComponent }
            let path = WorkspacePath.joining(base, name.dropFirst(3).replacingOccurrences(of: ".", with: "/"))
            return ["\(path).lua", "\(path)/init.lua"].filter(contains)
        }
        let isPath = name.contains("/")
        var path = isPath ? name : name.replacingOccurrences(of: ".", with: "/")
        if name.hasPrefix("./") || name.hasPrefix("../") {
            path = WorkspacePath.joining((file as NSString).deletingLastPathComponent, name)
        }
        for end in ["\(path).lua", "\(path)/init.lua"] {
            let found = (pathsByName[(end as NSString).lastPathComponent] ?? []).filter { $0 == end || $0.hasSuffix("/" + end) }
            guard found.count > 1 else {
                if found.isEmpty { continue }
                return found
            }
            let folders = file.split(separator: "/")
            let shared = found.map { path in zip(path.split(separator: "/"), folders).prefix { $0 == $1 }.count }
            let nearest = shared.max() ?? 0
            return zip(found, shared).filter { $1 == nearest }.map(\.0)
        }
        return []
    }

    /// A file by its path from any folder, for `dofile("tools/setup.lua")`.
    func files(atPath path: String) -> [String] {
        (pathsByName[(path as NSString).lastPathComponent] ?? []).filter { $0 == path || $0.hasSuffix("/" + WorkspacePath.joining("", path)) }
    }

    private func contains(_ path: String) -> Bool {
        pathsByName[(path as NSString).lastPathComponent]?.contains(path) == true
    }
}
