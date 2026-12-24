import Foundation

// Names and paths, in the order Rust looks them up: local names, the module, crates, the prelude.
extension RustResolver {
    /// What a path such as `crate::orders::Order` leads to from a place in the source.
    func entities(
        at path: some Collection<String>, _ namespace: Namespace, from site: Site, depth: Int
    ) -> [Entity] {
        guard depth < Self.maxDepth, let first = path.first,
              let (module, moduleScope) = graph.location(of: site.scope, in: site.file.filePath) else { return [] }
        var rest = path.dropFirst()
        var current: [Entity]
        switch first {
        case "":
            guard let name = rest.popFirst() else { return [] }
            current = extern(name, from: module)
        case "crate", "self", "super":
            current = ancestor(first, of: module)
        case "Self":
            // `Self::Item` in an `impl` block is the one that block declares.
            if let name = rest.first, let own = ownItem(name, at: site) {
                current = [own]
                rest = rest.dropFirst()
            } else {
                current = selfEntity(at: site, depth: depth + 1).map { [$0] } ?? []
            }
        default:
            current = lookup(
                first, rest.isEmpty ? namespace : .type, from: site, module: module, moduleScope: moduleScope, depth: depth + 1
            )
        }
        while let name = rest.popFirst() {
            if name == "super" {
                current = current.compactMap { if case .module(let index) = $0 { ancestor(name, of: index).first } else { nil } }
            } else {
                current = members(named: name, of: current, rest.isEmpty ? namespace : .type, from: module, depth: depth + 1)
            }
        }
        return current
    }

    private func ancestor(_ word: String, of module: Int) -> [Entity] {
        switch word {
        case "crate": [.module(root(of: module))]
        case "super": graph.modules[module].parent.map { [.module($0)] } ?? []
        default: [.module(module)]
        }
    }

    /// The root of the module's crate. A file that no crate declares belongs to the library beside it.
    private func root(of module: Int) -> Int { graph.crates[graph.modules[module].crate].root }

    private func extern(_ name: String, from module: Int) -> [Entity] {
        switch graph.extern(name, from: graph.modules[module].crate) {
        case .crate(let crate)?: [.module(graph.crates[crate].root)]
        case .external(let name)?: [.external(name)]
        case nil: []
        }
    }

    // MARK: - One name

    private func lookup(
        _ name: String, _ namespace: Namespace, from site: Site, module: Int, moduleScope: String, depth: Int
    ) -> [Entity] {
        if namespace != .macro, let binding = binding(name, namespace, at: site) {
            return [.local(binding, file: site.file.filePath)]
        }
        // Items inside a function are visible in it only. The members of a type are not visible by name at all.
        var scope = site.scope
        while scope != moduleScope, !scope.isEmpty {
            if isFunction(scope, in: site.file) {
                let items = items(named: name, namespace, in: scope, of: site.file, module: module, depth: depth)
                if !items.isEmpty { return items }
            }
            scope = scope.range(of: "::", options: .backwards).map { String(scope[..<$0.lowerBound]) } ?? ""
        }
        let found = moduleMembers(named: name, namespace, in: module, from: module, depth: depth)
        if !found.isEmpty { return found }
        if namespace == .macro {
            let macros = macros(named: name, in: graph.modules[module].crate)
            if !macros.isEmpty { return macros }
            if RustStandardNames.macros.contains(name) { return [.external("std::\(name)")] }
        }
        // `#[serde(...)]` belongs to a derive macro and has no declaration, so its name leads to the crate.
        if namespace != .call {
            let crate = extern(name, from: module)
            if !crate.isEmpty { return crate }
        }
        if let path = RustStandardNames.prelude[name] { return [.external(path)] }
        if RustStandardNames.primitives.contains(name) { return [.primitive(name)] }
        return unlisted(name, namespace, in: module)
    }

    /// A name that is not written as a declaration or import: one that a glob from outside brings in, or that a macro
    /// probably makes.
    private func unlisted(_ name: String, _ namespace: Namespace, in module: Int) -> [Entity] {
        let imported = globMember(named: name, namespace, in: module)
        return imported.isEmpty ? generated(named: name, in: module).map(Entity.generated) : imported
    }

    /// A name that only one glob from outside the workspace can bring in must come from it.
    private func globMember(named name: String, _ namespace: Namespace, in module: Int) -> [Entity] {
        let globs = externalGlobs(in: module, forMacros: namespace == .macro)
        return globs.count == 1 ? [.external("\(globs[0])::\(name)")] : []
    }

    /// The binding of a name that is visible at an offset. The one that starts last hides the others.
    func binding(_ name: String, _ namespace: Namespace, at site: Site) -> RustFileFacts.Binding? {
        site.facts.bindings
            .filter { binding in
                binding.name == name && binding.isVisible(at: site.offset)
                    && (binding.kind == .typeParameter) == (namespace == .type || (namespace == .any && name.first?.isUppercase == true))
            }
            .max { $0.visibleFrom < $1.visibleFrom }
    }

    private func isFunction(_ scope: String, in file: FileIndexSnapshot) -> Bool {
        table.declarations.entries(named: SymbolTable.baseName(of: scope), in: file.filePath).contains {
            $0.qualifiedName == scope && ($0.kind == .function || $0.kind == .method)
        }
    }

    // MARK: - Modules

    /// Following a glob counts as this many steps, because each one can lead to several others.
    private static let globDepth = 6

    /// Names that code in module `origin` can use from a module: what it declares, imports, and brings in by globs.
    func moduleMembers(
        named name: String, _ namespace: Namespace, in module: Int, from origin: Int, depth: Int, throughGlobs: Bool = true
    ) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        var found: [Entity] = []
        for place in graph.modules[module].places {
            guard let file = table.files[place.file] else { continue }
            found += items(
                named: name, namespace, in: place.scope, of: file, module: module, depth: depth, throughGlobs: throughGlobs
            )
        }
        return found.unique
            .filter { entity in
                // A name that only the module itself can use is not there for others.
                if module == origin || graph.isAncestor(module, of: origin) { return true }
                switch entity {
                case .declaration(let declaration): return declaration.modifiers.contains("pub") || declaration.kind == .macro
                case .module(let index): return graph.modules[index].isPublic || graph.modules[index].parent != module
                default: return true
                }
            }
    }

    private func items(
        named name: String, _ namespace: Namespace, in scope: String, of file: FileIndexSnapshot, module: Int, depth: Int,
        throughGlobs: Bool = true
    ) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        let isModule = graph.modules[module].places.contains(RustModuleGraph.Place(file: file.filePath, scope: scope))
        var found: [Entity] = []
        if isModule, namespace == .type || namespace == .any {
            found = (graph.modules[module].children[name] ?? []).map(Entity.module)
        }
        found += table.declarations.entries(named: name, in: file.filePath).filter { declaration in
            (declaration.enclosingSymbol ?? "") == scope && declaration.kind != .extension
                && (declaration.kind != .module || !isModule) && namespace.includes(declaration.kind)
        }.map(Entity.declaration)
        let uses = (file.rust ?? RustFileFacts()).uses.filter { $0.scope == scope }
        // `mod spawn; pub use spawn::spawn;` gives one name to a module and a function.
        if found.allSatisfy({ $0.module != nil }), found.isEmpty || namespace == .any {
            for use in uses where use.name == name {
                found += imported(use, namespace, in: file, module: module, depth: depth + 1)
            }
        }
        if found.isEmpty, throughGlobs {
            let globs = uses.filter { $0.isGlob && (namespace == .macro || !$0.isForMacros) }
            found = members(named: name, namespace, ofGlobs: globs, in: file, module: module, depth: depth + Self.globDepth)
        }
        return found.unique
    }

    /// Searches the modules that globs bring in, then those that their globs bring in, visiting each once. Modules
    /// often bring each other in.
    private func members(
        named name: String, _ namespace: Namespace, ofGlobs globs: [RustFileFacts.Use], in file: FileIndexSnapshot,
        module: Int, depth: Int
    ) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        var visited: Set<Entity> = [.module(module)]
        var level = globs.flatMap { imported($0, .type, in: file, module: module, depth: depth + 1) }
        while !level.isEmpty {
            level = level.unique.filter { visited.insert($0).inserted }
            let found = level.flatMap { source -> [Entity] in
                switch source {
                case .module(let index):
                    moduleMembers(named: name, namespace, in: index, from: module, depth: depth + 1, throughGlobs: false)
                case .external: []
                default: members(named: name, of: [source], namespace, from: module, depth: depth + 1)
                }
            }
            if !found.isEmpty { return found }
            level = level.flatMap { source -> [Entity] in
                guard case .module(let index) = source else { return [] }
                return globSources(of: index, forMacros: namespace == .macro, depth: depth + 1)
            }
        }
        return []
    }

    /// What the globs in a module's own scope bring in.
    private func globSources(of module: Int, forMacros: Bool, depth: Int) -> [Entity] {
        graph.modules[module].places.flatMap { place -> [Entity] in
            guard let file = table.files[place.file] else { return [] }
            return (file.rust ?? RustFileFacts()).uses
                .filter { $0.isGlob && (forMacros || !$0.isForMacros) && isUsed($0, in: place) }
                .flatMap { imported($0, .type, in: file, module: module, depth: depth) }
        }
    }

    /// What an import brings in. Its path starts at a module, a crate or, before the 2018 edition, the crate's root.
    private func imported(
        _ use: RustFileFacts.Use, _ namespace: Namespace, in file: FileIndexSnapshot, module: Int, depth: Int
    ) -> [Entity] {
        guard depth < Self.maxDepth, let first = use.path.first else { return [] }
        var rest = use.path.dropFirst()
        var current: [Entity] = []
        if first.isEmpty || ["crate", "self", "super"].contains(first) {
            if first.isEmpty {
                current = rest.popFirst().map { extern($0, from: module) } ?? []
            } else {
                current = ancestor(first, of: module)
            }
        } else {
            let namespace: Namespace = rest.isEmpty ? namespace : .type
            // An import cannot start at the name it brings in, so other imports are asked only for other names.
            current = (graph.modules[module].children[first] ?? []).map(Entity.module)
                + table.declarations.entries(named: first, in: file.filePath).filter {
                    ($0.enclosingSymbol ?? "") == use.scope && $0.kind.isType
                }.map(Entity.declaration)
            if current.isEmpty { current = extern(first, from: module) }
            if current.isEmpty, use.name != first {
                current = moduleMembers(
                    named: first, namespace, in: module, from: module, depth: depth + 1, throughGlobs: !use.isGlob
                )
            }
            let root = root(of: module)
            if current.isEmpty, root != module {
                current = moduleMembers(
                    named: first, namespace, in: root, from: module, depth: depth + 1, throughGlobs: !use.isGlob
                )
            }
            // A crate that no manifest declares is still named here.
            if current.isEmpty, !rest.isEmpty { current = [.external(first)] }
        }
        while let name = rest.popFirst() {
            current = name == "super"
                ? current.compactMap { if case .module(let index) = $0 { ancestor(name, of: index).first } else { nil } }
                : members(named: name, of: current, rest.isEmpty ? namespace : .type, from: module, depth: depth + 1)
        }
        return current
    }

    /// The names of an import itself, which can be followed one by one.
    func importedEntities(_ path: [String], at site: Site) -> [Entity] {
        guard let module = graph.module(at: site.scope, in: site.file.filePath) else { return [] }
        let use = RustFileFacts.Use(path: path, name: path.last, scope: site.scope, isPublic: false)
        return imported(use, path.count == 1 ? .type : .any, in: site.file, module: module, depth: 0)
    }

    /// The modules outside the workspace from which a module gets names that this reader cannot list, by its own
    /// globs or those of the modules it brings in whole.
    func externalGlobs(in module: Int, forMacros: Bool = false) -> [String] {
        var found: [String] = []
        var visited: Set<Int> = []
        var pending = [module]
        while let current = pending.popLast() {
            guard visited.insert(current).inserted, visited.count <= Self.maxDepth else { continue }
            for source in globSources(of: current, forMacros: forMacros, depth: Self.globDepth) {
                if case .external(let path) = source { found.append(path) }
                if case .module(let index) = source { pending.append(index) }
            }
        }
        // `core` and `alloc` hold nothing that `std` does not offer too.
        let isStandard = !found.isEmpty && found.allSatisfy { RustModuleGraph.standardCrates.contains($0) }
        return isStandard ? ["std"] : found.unique
    }

    /// Whether an import is written in a module's own scope or in a function there.
    private func isUsed(_ use: RustFileFacts.Use, in place: RustModuleGraph.Place) -> Bool {
        graph.location(of: use.scope, in: place.file)?.scope == place.scope
    }

    /// Where a macro call in a module is given a name, for a name that the module does not declare itself.
    func generated(named name: String, in module: Int) -> [NavigationTarget] {
        graph.modules[module].places.flatMap { place in
            (table.files[place.file]?.rust?.itemMacros ?? []).filter { $0.scope == place.scope }.flatMap { call in
                call.arguments.filter { $0.name == name }.prefix(1).map { argument in
                    NavigationTarget(
                        id: "macro:\(place.file):\(argument.range.offset)", title: name,
                        subtitle: "\(call.name)! · \(place.file):\(argument.range.line)", filePath: place.file,
                        offset: argument.range.offset, line: argument.range.line, symbolKind: .macro,
                        destinationKind: .source(at: place.file)
                    )
                }
            }
        }
    }

    /// `macro_rules!` macros are visible by their order in the source, across the files of a crate.
    private func macros(named name: String, in crate: Int) -> [Entity] {
        table.declarations[name].filter { declaration in
            guard declaration.language == .rust, declaration.kind == .macro,
                  let module = graph.module(at: "", in: declaration.filePath) else { return false }
            return graph.modules[module].crate == crate
        }.map(Entity.declaration)
    }

    // MARK: - After `::`

    private func members(
        named name: String, of entities: [Entity], _ namespace: Namespace, from origin: Int, depth: Int
    ) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        return entities.flatMap { entity -> [Entity] in
            switch entity {
            case .module(let module):
                let found = moduleMembers(named: name, namespace, in: module, from: origin, depth: depth + 1)
                // An exported macro is at the root of its crate, wherever it is written.
                let isRoot = graph.modules[module].parent == nil && (namespace == .macro || namespace == .any)
                let macros = found.isEmpty && isRoot ? macros(named: name, in: graph.modules[module].crate) : []
                let all = found + macros
                return all.isEmpty ? unlisted(name, namespace, in: module) : all
            case .declaration(let declaration):
                return associated(name, with: declaration, namespace, depth: depth + 1)
            case .local(let binding, let file):
                guard let file = table.files[file], let bounds = binding.type else { return [] }
                let site = Site(file: file, scope: "", offset: binding.range.offset)
                guard let type = type(from: bounds, at: site, depth: depth + 1) else { return [] }
                return pathEntities(members(named: name, of: type, isCall: nil, depth: depth + 1))
            case .primitive(let type):
                return [.external("std::primitive::\(type)::\(name)")]
            case .external(let path):
                return [.external("\(path)::\(name)")]
            case .generated:
                return []
            }
        }.unique
    }

    /// A variant, constant, function or type that belongs to a declared type.
    private func associated(
        _ name: String, with declaration: SymbolDeclaration, _ namespace: Namespace, depth: Int
    ) -> [Entity] {
        guard declaration.kind.isType || declaration.kind == .typeAlias else { return [] }
        let owner: TypeValue? = declaration.kind == .typeAlias
            ? declaredType(of: declaration, depth: depth + 1) : .declared(declaration, arguments: [])
        guard let owner else { return [] }
        return pathEntities(members(named: name, of: owner, isCall: namespace == .call ? true : nil, depth: depth + 1))
    }

    private func pathEntities(_ members: Members) -> [Entity] {
        members.found.isEmpty ? members.external.map { [.external($0)] } ?? [] : members.found.map { .declaration($0.declaration) }
    }

    private func ownItem(_ name: String, at site: Site) -> Entity? {
        guard let block = site.facts.implementations.filter({ $0.contains(site.offset) }).max(by: { $0.start < $1.start }) else {
            return nil
        }
        let found = table.declarations.entries(named: name, in: site.file.filePath).filter {
            self.block(around: $0) == block && $0.kind != .extension
                && $0.enclosingSymbol.map(SymbolTable.baseName) == SymbolTable.baseName(of: block.target)
        }
        return found.single.map(Entity.declaration)
    }

    private func selfEntity(at site: Site, depth: Int) -> Entity? {
        switch selfType(at: site, depth: depth) {
        case .declared(let declaration, _)?: .declaration(declaration)
        case .primitive(let name)?: .primitive(name)
        case .external(let path, _)?: .external(path)
        default: nil
        }
    }
}

extension RustResolver.Namespace {
    func includes(_ kind: SymbolKind) -> Bool {
        switch self {
        case .type: kind.isType || kind == .typeAlias || kind == .module
        case .call: kind.isCallable && kind != .macro || kind == .variable || kind == .typeAlias
        // An attribute macro is a function in its own crate.
        case .macro: kind == .macro || kind == .function
        case .any: true
        }
    }
}

extension Array where Element: Hashable {
    /// The elements without repeats, in their first order.
    var unique: [Element] {
        var seen: Set<Element> = []
        return filter { seen.insert($0).inserted }
    }
}
