import Foundation

/// The crates of a workspace and the modules in each, found from `Cargo.toml` and by following `mod` from each
/// crate's first file.
struct RustModuleGraph: Sendable {
    struct Crate: Sendable {
        /// The name in code.
        let name: String
        /// The index of its root module.
        let root: Int
        /// The index of its package, if a manifest covers it.
        let package: Int?
        let isLibrary: Bool
    }

    /// A file, or an inline module or macro body in one, by its qualified name.
    struct Place: Hashable, Sendable {
        let file: String
        let scope: String
    }

    struct Module: Sendable {
        let crate: Int
        let file: String
        /// The qualified name of an inline module in its file, and empty for the file itself.
        let scope: String
        let name: String
        /// Whether code outside its parent can name it.
        let isPublic: Bool
        let parent: Int?
        /// A name can have several files when `#[cfg]` chooses between them.
        fileprivate(set) var children: [String: [Int]] = [:]
        /// Bodies of macros without parameters whose items the module also has.
        fileprivate(set) var expansions: [Place] = []

        /// Everywhere the module's items are written.
        var places: [Place] { [Place(file: file, scope: scope)] + expansions }
    }

    /// The crates that come with Rust. Code can name them without a dependency.
    static let standardCrates: Set<String> = ["std", "core", "alloc", "proc_macro", "test"]

    private(set) var crates: [Crate] = []
    private(set) var modules: [Module] = []
    let packages: [CargoPackage]
    /// By file and then by scope. A file that several crates share belongs to the first of them.
    private var modulesByFile: [String: [String: Int]] = [:]
    private var libraryByPackage: [Int: Int] = [:]
    /// The macros seen so far in the crate that is being added.
    private var macroBodies: [String: [Place]] = [:]
    private var libraryByName: [String: Int] = [:]
    private var packageByDirectory: [String: Int] = [:]
    /// The packages that `cargo vendor` copied into the repository, by name. Several versions of one stay apart.
    private var vendoredPackages: [String: [Int]] = [:]

    init(packages: [CargoPackage] = [], table: SymbolTable) {
        self.packages = packages
        let files = table.paths(of: .rust)
        for (index, package) in packages.enumerated() {
            packageByDirectory[package.directory] = index
            if package.directory.split(separator: "/").contains("vendor") {
                vendoredPackages[package.name, default: []].append(index)
            }
        }
        for (index, package) in packages.enumerated() {
            // The library comes first, so a file that a program also declares counts as the library's.
            let targets = package.targets(in: files).sorted { $0.kind == .library && $1.kind != .library }
            for target in targets {
                add(named: target.crateName, from: target.path, package: index, isLibrary: target.kind == .library, table)
            }
        }
        // Files that no crate declares, or that have no manifest, start a crate of their own.
        let rest = files.filter { modulesByFile[$0] == nil }.sorted {
            (Self.rootRank($0), $0.split(separator: "/").count, $0) < (Self.rootRank($1), $1.split(separator: "/").count, $1)
        }
        for file in rest where modulesByFile[file] == nil {
            let folder = ((file as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let stem = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
            add(
                named: CargoPackage.crateName(of: stem == "lib" || stem == "main" ? folder : stem), from: file,
                package: package(of: file), isLibrary: stem == "lib", table
            )
        }
    }

    private static func rootRank(_ path: String) -> Int {
        let name = (path as NSString).lastPathComponent
        return name == "lib.rs" ? 0 : name == "main.rs" ? 1 : name == "mod.rs" ? 2 : 3
    }

    private func package(of file: String) -> Int? {
        WorkspacePath.ancestors(of: file).lazy.compactMap { packageByDirectory[$0] }.first
    }

    // MARK: - Building

    private mutating func add(
        named name: String, from file: String, package: Int?, isLibrary: Bool, _ table: SymbolTable
    ) {
        let crate = crates.count
        crates.append(Crate(name: name, root: modules.count, package: package, isLibrary: isLibrary))
        if isLibrary {
            if let package { libraryByPackage[package] = libraryByPackage[package] ?? crate }
            libraryByName[name] = libraryByName[name] ?? crate
        }
        var visited: Set<String> = []
        macroBodies = [:]
        addFile(file, named: name, isPublic: true, parent: nil, crate: crate, table, visited: &visited)
    }

    private mutating func addFile(
        _ file: String, named name: String, isPublic: Bool, parent: Int?, crate: Int, _ table: SymbolTable,
        visited: inout Set<String>
    ) {
        // A module that declares itself would never end.
        guard let facts = table.files[file]?.rust, visited.insert(file).inserted else { return }
        let index = append(Module(crate: crate, file: file, scope: "", name: name, isPublic: isPublic, parent: parent))
        let folder = (file as NSString).deletingLastPathComponent
        let stem = ((file as NSString).lastPathComponent as NSString).deletingPathExtension
        // `orders.rs` keeps its modules in `orders/`. A crate's first file and `mod.rs` keep them beside them.
        let base = parent == nil || stem == "mod" ? folder : WorkspacePath.joining(folder, stem)
        addModules(of: facts, in: file, root: index, prefix: "", folder: folder, base: base, table, visited: &visited)
        // Macros are visible by their order in the source, so the files read by now hold those that are called here.
        for declaration in table.files[file]?.declarations ?? [] where declaration.kind == .macro {
            macroBodies[declaration.name, default: []].append(Place(file: file, scope: "\(declaration.qualifiedName)!"))
        }
        for call in facts.itemMacros where !call.hasArguments {
            for body in macroBodies[call.name] ?? [] {
                guard let owner = modulesByFile[file]?[call.scope], modules[owner].crate == crate,
                      let source = table.files[body.file]?.rust else { continue }
                modules[owner].expansions.append(body)
                if modulesByFile[body.file]?[body.scope] == nil { modulesByFile[body.file, default: [:]][body.scope] = owner }
                addModules(
                    of: source, in: body.file, root: owner, prefix: body.scope, folder: folder, base: base, table,
                    visited: &visited
                )
            }
        }
    }

    /// Adds the modules that a file declares inside the scope `prefix`, which stands for the module `root`.
    ///
    /// - Parameters:
    ///   - folder: Where the paths in `#[path]` attributes start.
    ///   - base: Where the files of the modules are otherwise.
    private mutating func addModules(
        of facts: RustFileFacts, in file: String, root: Int, prefix: String, folder: String, base: String,
        _ table: SymbolTable, visited: inout Set<String>
    ) {
        let crate = modules[root].crate
        var byScope = [prefix: root]
        for declared in facts.modules {
            guard let owner = byScope[declared.scope] else { continue }
            let inline = declared.scope.dropFirst(prefix.count).replacingOccurrences(of: "::", with: "/")
            if declared.isInline {
                let scope = declared.scope.isEmpty ? declared.name : "\(declared.scope)::\(declared.name)"
                byScope[scope] = append(Module(
                    crate: crate, file: file, scope: scope, name: declared.name, isPublic: declared.isPublic, parent: owner
                ))
            } else {
                let directory = WorkspacePath.joining(base, inline)
                let candidates = declared.path.map { [WorkspacePath.joining(inline.isEmpty ? folder : directory, $0)] }
                    ?? [WorkspacePath.joining(directory, "\(declared.name).rs"), WorkspacePath.joining(directory, "\(declared.name)/mod.rs")]
                guard let found = candidates.first(where: { table.files[$0] != nil }) else { continue }
                addFile(
                    found, named: declared.name, isPublic: declared.isPublic, parent: owner, crate: crate, table,
                    visited: &visited
                )
            }
        }
    }

    private mutating func append(_ module: Module) -> Int {
        let index = modules.count
        modules.append(module)
        if modulesByFile[module.file]?[module.scope] == nil { modulesByFile[module.file, default: [:]][module.scope] = index }
        if let parent = module.parent { modules[parent].children[module.name, default: []].append(index) }
        return index
    }

    // MARK: - Asking

    /// The innermost module that holds `scope` in a file.
    func module(at scope: String, in file: String) -> Int? { location(of: scope, in: file)?.module }

    /// The innermost module that holds `scope` in a file, and the scope that is the module's own there.
    func location(of scope: String, in file: String) -> (module: Int, scope: String)? {
        guard let scopes = modulesByFile[file] else { return nil }
        var scope = scope[...]
        while !scope.isEmpty {
            if let module = scopes[String(scope)] { return (module, String(scope)) }
            scope = scope.range(of: "::", options: .backwards).map { scope[..<$0.lowerBound] } ?? ""
        }
        return scopes[""].map { ($0, "") }
    }

    enum Extern: Hashable {
        case crate(Int)
        case external(String)
    }

    /// The crate that a name refers to in the code of `crate`, or `nil` when its manifest declares none.
    func extern(_ name: String, from crate: Int) -> Extern? {
        let package = crates[crate].package
        if let package, let dependency = packages[package].dependencies.first(where: { $0.name == name }) {
            let local = (dependency.directory.flatMap { packageByDirectory[$0] }
                ?? vendoredPackages[dependency.package]?.single).flatMap { libraryByPackage[$0] }
            return local.map(Extern.crate) ?? .external(CargoPackage.crateName(of: dependency.package))
        }
        // Programs, tests and examples use their own package's library by its name.
        if let package, let library = libraryByPackage[package], crates[library].name == name { return .crate(library) }
        if Self.standardCrates.contains(name) { return libraryByName[name].map(Extern.crate) ?? .external(name) }
        // Without a manifest, a library beside the code is the only thing its name can mean.
        return package == nil ? libraryByName[name].map(Extern.crate) : nil
    }

    func isAncestor(_ module: Int, of other: Int) -> Bool {
        var current: Int? = other
        while let index = current {
            if index == module { return true }
            current = modules[index].parent
        }
        return false
    }

    /// `crate::orders::model`, as a reader would write it.
    func path(of module: Int) -> String {
        var names: [String] = []
        var current: Int? = module
        while let index = current {
            names.append(modules[index].name)
            current = modules[index].parent
        }
        return names.reversed().joined(separator: "::")
    }
}
