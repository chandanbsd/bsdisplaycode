import Foundation

/// A package description of LuaRocks. It is Lua code, of which only what is written down is read.
public struct Rockspec: Hashable, Sendable, Identifiable {
    /// The file's path in the workspace.
    public let id: String
    public let package: String
    public let version: String?
    /// Other packages with their constraints, such as `luasocket >= 3.0`.
    public let dependencies: [String]
    /// The files of its modules, relative to the workspace.
    let modules: [String: String]

    public var directory: String { (id as NSString).deletingLastPathComponent }
}

/// The rockspecs of a workspace, and the version of Lua that it states.
public struct LuaProjectSummary: Sendable {
    public private(set) var rockspecs: [Rockspec] = []
    /// The version that a `.luarc.json` or `.tool-versions` names, by the file's path.
    private var versions: [String: String] = [:]
    /// The files that programs start from.
    public private(set) var entryPoints: [NavigationTarget] = []

    public init() {}

    static func reads(_ path: String) -> Bool {
        path.hasSuffix(".rockspec") || [".luarc.json", ".luarc.jsonc", ".tool-versions"].contains((path as NSString).lastPathComponent)
    }

    /// - Parameter manifests: The text of each file that `reads` accepts, by path.
    init(manifests: [String: String]) {
        for (path, text) in manifests.sorted(by: { $0.key < $1.key }) {
            if path.hasSuffix(".rockspec") {
                if let rockspec = Self.rockspec(text, at: path) { rockspecs.append(rockspec) }
            } else if path.hasSuffix(".tool-versions") {
                versions[path] = ToolVersions.version(of: "lua", in: text) ?? ToolVersions.version(of: "luajit", in: text).map { _ in "LuaJIT" }
            } else {
                versions[path] = Self.runtime.firstCapture(in: text)
            }
        }
    }

    private static let runtime = TextPattern(#""(?:runtime\.|Lua\.runtime\.)?version"\s*:\s*"([^"]+)""#)
    private static let number = TextPattern(#"(5\.[1-5])"#)

    public var isEmpty: Bool { rockspecs.isEmpty && entryPoints.isEmpty }

    /// The files of the modules that rockspecs name.
    var modules: [String: String] { rockspecs.reduce(into: [:]) { $0.merge($1.modules) { first, _ in first } } }

    /// The version of Lua, such as `5.1`, that code in a file is written for. LuaJIT follows 5.1.
    func version(forFile path: String) -> String? {
        let folders = WorkspacePath.ancestors(of: path)
        let stated = folders.lazy.compactMap { folder in
            versions.first { ($0.key as NSString).deletingLastPathComponent == folder }?.value
        }.first
        if let stated { return stated.contains("JIT") ? "5.1" : Self.number.firstCapture(in: stated) }
        let rockspec = folders.lazy.compactMap { folder in rockspecs.first { $0.directory == folder } }.first ?? rockspecs.first
        let requirement = rockspec?.dependencies.first { $0.split { !$0.isLetter }.first == "lua" }
        return requirement.flatMap(Self.number.firstCapture)
    }

    /// Reads `name = "text"` and `{ … }` at the top of a rockspec.
    private static func rockspec(_ text: String, at path: String) -> Rockspec? {
        let list = TokenList(LuaLexer.tokenize(text).filter { !$0.isComment })
        func table(_ name: String, in range: Range<Int>) -> Range<Int>? {
            list.firstIndex(in: range) { list.isAt($0, name) && list.isAt($0 + 1, "=") && list.isAt($0 + 2, "{") }
                .map { $0 + 3..<max($0 + 3, list.close(of: $0 + 2, limit: range.upperBound)) }
        }
        func string(_ name: String) -> String? {
            list.firstIndex(in: list.indices) { list.isAt($0, name) && list.isAt($0 + 1, "=") && list.kind($0 + 2) == .string }
                .map { list[$0 + 2].luaStringContents }
        }
        guard let package = string("package") else { return nil }
        let directory = (path as NSString).deletingLastPathComponent
        var modules: [String: String] = [:]
        if let build = table("build", in: list.indices), let range = table("modules", in: build) {
            for index in range where list.isAt(index, "=") && list.kind(index + 1) == .string {
                // `["shop.order"] = "src/order.lua"` or `shop = "src/shop.lua"`
                let name = list.isAt(index - 1, "]") ? list[index - 2].luaStringContents : list.text(index - 1)
                modules[name] = WorkspacePath.joining(directory, list[index + 1].luaStringContents)
            }
        }
        return Rockspec(
            id: path, package: package, version: string("version"),
            dependencies: (table("dependencies", in: list.indices) ?? 0..<0).filter { list.kind($0) == .string }.map { list[$0].luaStringContents },
            modules: modules
        )
    }

    /// `main.lua` is where LÖVE and many other programs start.
    mutating func readEntryPoints(from files: [FileIndexSnapshot]) {
        entryPoints = files.filter { $0.language == .lua && ($0.filePath as NSString).lastPathComponent == "main.lua" }
            .map(\.filePath).sorted().map { NavigationTarget(file: $0) }
    }
}
