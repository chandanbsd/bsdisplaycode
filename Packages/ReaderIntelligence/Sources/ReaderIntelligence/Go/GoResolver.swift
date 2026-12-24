import Foundation

/// Follows Go names through scopes, packages, imports, embedding and the types that the code writes down. It reads
/// only index data: nothing is built, and files for every platform count.
///
/// When a value's type is not written anywhere it can read, members with the name are candidates and never a
/// destination.
struct GoResolver: SymbolResolver {
    static let maxDepth = 24

    let table: SymbolTable
    let graph: GoPackageGraph
    /// What the functions of frameworks return.
    let results: FrameworkResults

    func covers(_ language: LanguageID) -> Bool { language == .go }

    /// What a name can lead to.
    enum Entity: Hashable {
        case package(Int)
        /// An import that is not in the workspace, by its path.
        case externalPackage(String)
        case declaration(SymbolDeclaration)
        case local(GoFileFacts.Binding, file: String)
        /// A name in a package outside the workspace: `net/http.Server.Close`, `builtin.len`, or a member of what
        /// something there gives, such as `net/http.Get()#0.Body`.
        case external(String)
    }

    /// A place in the source, from where names are looked up.
    struct Site {
        let file: FileIndexSnapshot
        let offset: Int

        var facts: GoFileFacts { file.go ?? GoFileFacts() }

        func at(_ offset: Int) -> Site { Site(file: file, offset: offset) }
    }

    func site(of declaration: SymbolDeclaration) -> Site? {
        table.files[declaration.filePath].map { Site(file: $0, offset: declaration.range.offset) }
    }

    // MARK: - Resolving

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution {
        let site = Site(file: file, offset: reference.range.offset)
        if reference.kind == .importModule {
            return resolution(of: [imported(reference.name, from: file.filePath)], for: reference)
        }
        guard let qualifier = reference.qualifier else {
            let found = lookup(reference.name, at: site)
            return found.isEmpty
                ? .unresolved("No declaration for '\(reference.name)' was found where this Go code can see it.")
                : resolution(of: found, for: reference)
        }
        return resolveMember(reference, of: qualifier, at: site)
    }

    private func resolution(of entities: [Entity], for reference: SymbolReference) -> ReferenceResolution {
        var seen: Set<String> = []
        let targets = entities.compactMap(target).filter { seen.insert($0.id).inserted }
        if targets.count == 1 { return ReferenceResolution(outcome: .resolved(targets[0])) }
        if targets.count > 1 {
            return ReferenceResolution(outcome: .ambiguous(
                targets.sorted { ($0.filePath, $0.offset) < ($1.filePath, $1.offset) },
                reason: "Several declarations of '\(reference.name)' match. Build constraints can choose between them."
            ))
        }
        for entity in entities {
            switch entity {
            case .external(let path), .externalPackage(let path):
                return ReferenceResolution(
                    outcome: .unresolved(reason: "'\(reference.name)' comes from '\(path)', which is not part of this workspace."),
                    external: ExternalSymbolReference(language: .go, dotted: path)
                )
            default: continue
            }
        }
        return .unresolved("No declaration for '\(reference.name)' was found.")
    }

    func target(_ entity: Entity) -> NavigationTarget? {
        switch entity {
        case .declaration(let declaration):
            return NavigationTarget(declaration: declaration)
        case .package(let index):
            return packageTarget(index)
        case .local(let binding, let file):
            let kind = binding.kind == .typeParameter ? "type parameter" : binding.kind.rawValue
            return NavigationTarget(
                id: "local:\(file):\(binding.range.offset)", title: binding.name,
                subtitle: "\(kind) · \(file):\(binding.range.line)", filePath: file, offset: binding.range.offset,
                line: binding.range.line, symbolKind: .variable, destinationKind: .source(at: file)
            )
        case .external, .externalPackage:
            return nil
        }
    }

    /// A package opens at the file that documents it: `doc.go`, or the one named after the package.
    private func packageTarget(_ index: Int) -> NavigationTarget? {
        let package = graph.packages[index]
        let names = ["doc.go", "\(package.name).go"]
        let files = package.files.filter { !$0.hasSuffix("_test.go") }
        guard let file = names.lazy.compactMap({ name in files.first { ($0 as NSString).lastPathComponent == name } }).first
            ?? files.first ?? package.files.first else { return nil }
        return NavigationTarget(
            id: "package:\(package.directory):\(package.name)", title: package.name,
            subtitle: package.directory.isEmpty ? file : package.directory, filePath: file, offset: 0, line: 1, symbolKind: .module,
            destinationKind: .source(at: file)
        )
    }

    // MARK: - Members

    private func resolveMember(_ reference: SymbolReference, of receiver: String, at site: Site) -> ReferenceResolution {
        if let expression = GoExpression(receiver) {
            // `orders.Order` looks like a member, and `orders` is a package.
            if case .name(let name) = expression.base, expression.steps.isEmpty {
                for entity in lookup(name, at: site) {
                    if let found = member(reference.name, ofPackage: entity, from: site.file) {
                        return found.isEmpty ? .unresolved("'\(name)' exports no '\(reference.name)' that this reader can see.")
                            : resolution(of: found, for: reference)
                    }
                }
            }
            if let type = type(of: expression, at: site, depth: 0) {
                let members = members(named: reference.name, of: type, from: site.file, depth: 0)
                if !members.isEmpty { return resolution(of: members, for: reference) }
                // `Key: value` in a map names an ordinary value.
                if reference.kind == .memberAccess, receiver.hasPrefix("<"), !isStructure(type) {
                    let found = lookup(reference.name, at: site)
                    if !found.isEmpty { return resolution(of: found, for: reference) }
                }
                return .unresolved("'\(self.name(of: type))' declares no '\(reference.name)' that this reader can see.")
            }
        }
        return candidates(for: reference)
            ?? .unresolved("The type of the value before '.\(reference.name)' is not written where this reader can follow it.")
    }

    /// Members with the name in any type, for a receiver whose type is not known.
    private func candidates(for reference: SymbolReference) -> ReferenceResolution? {
        let isCall = reference.kind == .call
        let found = table.declarations[reference.name].filter { declaration in
            declaration.language == .go && declaration.enclosingSymbol != nil
                && (isCall ? declaration.kind == .method : declaration.kind == .property)
        }
        guard !found.isEmpty else { return nil }
        let targets = found.sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) }
        return ReferenceResolution(outcome: .ambiguous(
            targets, reason: "The type of the value before '.\(reference.name)' is not known here. These types declare a '\(reference.name)'."
        ))
    }

    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        guard case .resolved(let target) = resolve(call, in: file).outcome,
              let declaration = table.declaration(for: target), declaration.kind == .function || declaration.kind == .method
        else { return nil }
        return declaration
    }

    // MARK: - Names

    /// What a plain name means at a place, in Go's order: the blocks around it, its package, the file's imports and
    /// the names that are always there.
    func lookup(_ name: String, at site: Site) -> [Entity] {
        let binding = site.facts.bindings
            .filter { $0.name == name && $0.kind != .field && $0.isVisible(at: site.offset) }.max { $0.visibleFrom < $1.visibleFrom }
        if let binding { return [.local(binding, file: site.file.filePath)] }
        // Types declared in a function are in its scope.
        let nested = table.declarations.entries(named: name, in: site.file.filePath).filter { declaration in
            declaration.kind.isType && declaration.enclosingSymbol.map { owner in
                site.file.declarations.contains {
                    $0.qualifiedName == owner && ($0.kind == .function || $0.kind == .method) && $0.range.offset < site.offset
                }
            } == true
        }
        if !nested.isEmpty { return nested.map(Entity.declaration) }
        if let package = graph.package(of: site.file.filePath) {
            let found = declarations(named: name, in: package, from: site.file)
            if !found.isEmpty { return found.map(Entity.declaration) }
        }
        if let imported = importedPackage(named: name, in: site.file) { return [imported] }
        for source in site.facts.imports where source.alias == "." {
            let found = member(name, ofPackage: imported(source.path, from: site.file.filePath), from: site.file) ?? []
            if found.contains(where: { if case .declaration = $0 { true } else { false } }) { return found }
        }
        return GoBuiltins.names.contains(name) ? [.external("builtin.\(name)")] : []
    }

    /// What a package declares under a name. Declarations in test files are there for tests only.
    private func declarations(named name: String, in package: Int, from file: FileIndexSnapshot) -> [SymbolDeclaration] {
        let isTest = file.filePath.hasSuffix("_test.go")
        return graph.packages[package].files.flatMap { path in
            isTest || !path.hasSuffix("_test.go") ? table.declarations.entries(named: name, in: path) : []
        }
        .filter { $0.enclosingSymbol == nil }
    }

    func imported(_ path: String, from file: String) -> Entity {
        graph.package(imported: path, from: file).map(Entity.package) ?? .externalPackage(path)
    }

    /// The import that a name stands for: by alias, by the name the package states, or by what its path suggests.
    func importedPackage(named name: String, in file: FileIndexSnapshot) -> Entity? {
        let imports = file.go?.imports ?? []
        if let aliased = imports.first(where: { $0.alias == name }) { return imported(aliased.path, from: file.filePath) }
        let plain = imports.filter { $0.alias == nil }.map { ($0.path, imported($0.path, from: file.filePath)) }
        let stated = plain.first { if case .package(let index) = $0.1 { graph.packages[index].name == name } else { false } }
        if let stated { return stated.1 }
        return plain.first { path, entity in
            if case .externalPackage = entity { GoImportName.matches(name, path: path) } else { false }
        }?.1
    }

    /// A name after a package, or `nil` when `entity` is no package. Only names with a capital are visible outside.
    func member(_ name: String, ofPackage entity: Entity, from file: FileIndexSnapshot) -> [Entity]? {
        switch entity {
        case .package(let index):
            return name.first?.isUppercase == true ? declarations(named: name, in: index, from: file).map(Entity.declaration) : []
        case .externalPackage(let path):
            return [.external("\(path).\(name)")]
        default:
            return nil
        }
    }
}

enum GoBuiltins {
    static let names: Set<String> = [
        "any", "append", "bool", "byte", "cap", "clear", "close", "comparable", "complex", "complex128", "complex64", "copy",
        "delete", "error", "false", "float32", "float64", "imag", "int", "int16", "int32", "int64", "int8", "iota", "len",
        "make", "max", "min", "new", "nil", "panic", "print", "println", "real", "recover", "rune", "string", "true", "uint",
        "uint16", "uint32", "uint64", "uint8", "uintptr",
    ]
    /// Builtin names that are types, whose methods, if any, are declared nowhere a reader can open.
    static let types: Set<String> = [
        "any", "bool", "byte", "comparable", "complex128", "complex64", "error", "float32", "float64", "int", "int16", "int32",
        "int64", "int8", "rune", "string", "uint", "uint16", "uint32", "uint64", "uint8", "uintptr",
    ]
}
