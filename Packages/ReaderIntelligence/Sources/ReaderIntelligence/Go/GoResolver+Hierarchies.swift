import Foundation

// A type implements an interface by having its methods, without saying so.
extension GoResolver {
    /// The interfaces of the workspace that a type implements, or those that an interface embeds.
    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard declaration.kind == .struct else {
            return declaration.kind == .protocol ? embedded(in: declaration).filter { $0.kind == .protocol } : []
        }
        let methods = table.files(ofPackageWith: declaration, in: graph).flatMap(\.declarations).filter {
            $0.kind == .method && $0.enclosingSymbol == declaration.qualifiedName
        }
        let interfaces = Set(methods.map(\.name)).flatMap { table.declarations[$0] }.compactMap(interface)
        return interfaces.unique.filter { implements(declaration, $0) }.sorted(by: SymbolDeclaration.isOrderedBefore)
    }

    /// The types of the workspace that implement an interface, and the interfaces that embed it.
    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard declaration.kind == .protocol else { return [] }
        let embedding = table.subtypes[declaration.name].filter {
            $0.language == .go && $0.kind == .protocol && embedded(in: $0).contains { $0.id == declaration.id }
        }
        // Whatever implements the interface has every method, so the rarest one leaves the fewest types to check.
        let required = requiredMethods(of: declaration)
        guard let methods = required, let rarest = methods.map({ implementers(of: $0.name) }).min(by: { $0.count < $1.count })
        else { return embedding }
        return embedding + rarest.filter { implements($0, declaration) }
    }

    /// The interface that a method declaration belongs to.
    private func interface(of method: SymbolDeclaration) -> SymbolDeclaration? {
        guard method.language == .go, method.kind == .method, let owner = method.enclosingSymbol else { return nil }
        return table.declarations.entries(named: SymbolTable.baseName(of: owner), in: method.filePath)
            .first { $0.kind == .protocol && $0.qualifiedName == owner }
    }

    /// The types that have a method, themselves or by embedding a type that has it.
    private func implementers(of method: String) -> [SymbolDeclaration] {
        var found: [SymbolDeclaration] = []
        var level = table.declarations[method].filter { $0.language == .go && $0.kind == .method }.compactMap { method -> SymbolDeclaration? in
            guard let owner = method.enclosingSymbol else { return nil }
            return table.files(ofPackageWith: method, in: graph).lazy.flatMap { self.table.declarations.entries(named: owner, in: $0.filePath) }
                .first { $0.kind == .struct && $0.enclosingSymbol == nil }
        }
        var visited: Set<String> = []
        while !level.isEmpty {
            level = level.filter { visited.insert($0.id).inserted }
            found += level
            level = level.flatMap { type in
                table.subtypes[type.name].filter { $0.language == .go && $0.kind == .struct && embedded(in: $0).contains { $0.id == type.id } }
            }
        }
        return found
    }

    private func embedded(in declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard let site = site(of: declaration) else { return [] }
        return declaration.conformances.compactMap { text in
            if case .declared(let type, _)? = type(from: text, at: site, depth: 0) { type } else { nil }
        }
    }

    // MARK: - Implementing

    /// Every method that an interface asks for. `nil` when it embeds an interface from outside the workspace, whose
    /// methods are not known, or asks for none.
    private func requiredMethods(of interface: SymbolDeclaration) -> [SymbolDeclaration]? {
        var methods: [SymbolDeclaration] = []
        var visited: Set<String> = []
        var pending = [interface]
        while let current = pending.popLast() {
            guard visited.insert(current.id).inserted else { continue }
            let parts = embedded(in: current)
            guard parts.count == current.conformances.count, parts.allSatisfy({ $0.kind == .protocol }) else { return nil }
            pending += parts
            methods += (table.files[current.filePath]?.declarations ?? []).filter {
                $0.kind == .method && $0.enclosingSymbol == current.qualifiedName
            }
        }
        return methods.isEmpty ? nil : methods
    }

    private func implements(_ type: SymbolDeclaration, _ interface: SymbolDeclaration) -> Bool {
        guard let methods = requiredMethods(of: interface), let file = table.files[type.filePath] else { return false }
        return methods.allSatisfy { method in
            members(named: method.name, of: .declared(type, arguments: []), from: file, depth: 0).contains { member in
                guard case .declaration(let declaration) = member, declaration.kind == .method else { return false }
                return signature(of: declaration) == signature(of: method)
            }
        }
    }

    /// A signature without package names, since the same type is written differently inside and outside its package.
    private func signature(of method: SymbolDeclaration) -> String? {
        table.files[method.filePath]?.go?.types[method.range.offset].map { Self.packageName.removingMatches(in: $0) }
    }

    private static let packageName = TextPattern(#"\b\w+\.(?=\w)"#)
}

private extension SymbolTable {
    /// The files of the package that a declaration is in.
    func files(ofPackageWith declaration: SymbolDeclaration, in graph: GoPackageGraph) -> [FileIndexSnapshot] {
        let paths = graph.package(of: declaration.filePath).map { graph.packages[$0].files } ?? [declaration.filePath]
        return paths.compactMap { files[$0] }
    }
}
