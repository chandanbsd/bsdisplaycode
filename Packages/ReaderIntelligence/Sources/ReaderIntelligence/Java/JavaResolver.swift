import Foundation

/// Resolves Java names through scope, imports, packages, inherited members and the build's declared modules.
/// Overloads are told apart by their number of parameters only, so equal counts stay candidates.
struct JavaResolver: SymbolResolver {
    let table: SymbolTable
    let visibility: JavaVisibility

    func covers(_ language: LanguageID) -> Bool { language == .java }

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution {
        let matches = Lookup(reference, in: file, resolver: self).declarations()
        guard !matches.isEmpty else {
            return .unresolved(
                "No visible Java declaration for '\(reference.name)' in this scope. Check imports and available dependency sources."
            )
        }
        return ReferenceResolution(matches, ambiguity: "Several Java declarations match this reference.")
    }

    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        let matches = Lookup(call, in: file, resolver: self).declarations()
        return matches.count == 1 ? matches[0] : nil
    }

    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard let file = table.files[declaration.filePath] else { return [] }
        return declaration.conformances.flatMap { base in
            types(named: base, at: declaration, in: file).sorted(by: SymbolDeclaration.isOrderedBefore)
        }
    }

    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        table.subtypes[declaration.name].filter { candidate in
            guard candidate.id != declaration.id, let file = table.files[candidate.filePath] else { return false }
            return types(named: declaration.name, at: candidate, in: file).contains { $0.id == declaration.id }
        }
    }

    private func types(
        named name: String, at declaration: SymbolDeclaration, in file: FileIndexSnapshot
    ) -> [SymbolDeclaration] {
        let reference = SymbolReference(name: name, filePath: file.filePath, range: declaration.range, kind: .typeReference)
        return Lookup(reference, in: file, resolver: self).types(named: name)
    }

    // MARK: - Visibility

    fileprivate func isVisible(_ declaration: SymbolDeclaration, from file: FileIndexSnapshot) -> Bool {
        guard declaration.language == .java else { return false }
        if declaration.filePath == file.filePath { return true }
        guard visibility.allows(declaration.filePath, from: file.filePath) else { return false }
        if declaration.modifiers.contains("private") { return false }
        if file.filePath.contains("/main/"), declaration.filePath.contains("/test/") { return false }
        return declaration.modifiers.contains("public")
            || table.files[declaration.filePath]?.java?.package == file.java?.package
            || isInterfaceMember(declaration)
    }

    /// Members of an interface are public without saying so.
    private func isInterfaceMember(_ declaration: SymbolDeclaration) -> Bool {
        guard let owner = declaration.enclosingSymbol else { return false }
        return table.declarations[SymbolTable.baseName(of: owner)]
            .contains { $0.kind == .protocol && $0.qualifiedName == owner }
    }
}

/// One reference, seen from where it is written.
private struct Lookup {
    let reference: SymbolReference
    let file: FileIndexSnapshot
    let facts: JavaFileFacts
    let resolver: JavaResolver
    /// The types that enclose the reference, innermost first.
    let owners: [SymbolDeclaration]

    init(_ reference: SymbolReference, in file: FileIndexSnapshot, resolver: JavaResolver) {
        let facts = file.java ?? JavaFileFacts()
        self.reference = reference
        self.file = file
        self.facts = facts
        self.resolver = resolver
        owners = file.declarations
            .filter { $0.kind.isType && facts.scope(of: $0, contains: reference.range.offset) }.reversed()
    }

    private var ownerNames: Set<String> { Set(owners.map(\.qualifiedName)) }

    func declarations() -> [SymbolDeclaration] {
        if reference.kind == .importModule {
            let name = "\(reference.qualifier ?? "").\(reference.name)"
            return visible(named: reference.name).filter { $0.qualifiedName == name }
        }
        if reference.qualifier == nil, let variable = localVariable(named: reference.name) { return [variable] }
        let members = members(of: receivers())
        if !members.isEmpty || reference.qualifier != nil { return members }
        let imported = staticallyImported()
        return imported.isEmpty ? types(named: reference.name) : imported
    }

    private func visible(named name: String) -> [SymbolDeclaration] {
        resolver.table.declarations[name].filter { resolver.isVisible($0, from: file) }
    }

    private func localVariable(named name: String) -> SymbolDeclaration? {
        file.declarations.last {
            $0.name == name && $0.kind == .variable && facts.scope(of: $0, contains: reference.range.offset)
        }
    }

    /// The types a simple name can mean here. An explicit import outranks the file's own package, which outranks
    /// `java.lang`, wildcard imports and types nested in the enclosing ones.
    func types(named name: String) -> [SymbolDeclaration] {
        let types = visible(named: name).filter(\.kind.isType)
        let imports = file.imports.filter { $0.hasSuffix(".\(name)") }
        if !imports.isEmpty { return types.filter { imports.contains($0.qualifiedName) } }

        let packageName = facts.package.isEmpty ? name : "\(facts.package).\(name)"
        let samePackage = types.filter { $0.qualifiedName == packageName }
        if !samePackage.isEmpty { return samePackage }

        let ownerNames = ownerNames
        return types.filter { type in
            type.qualifiedName == "java.lang.\(name)"
                || file.imports.contains("\(type.qualifiedName.dropLast(name.count))*")
                || type.enclosingSymbol.map(ownerNames.contains) == true
        }
    }

    /// The types whose members the reference can name: the enclosing types, or the type of its qualifier.
    private func receivers() -> [SymbolDeclaration] {
        guard let qualifier = reference.qualifier, qualifier != "this" else { return owners }
        if qualifier == "super" { return (owners.first?.conformances ?? []).flatMap(types) }
        let ownerNames = ownerNames
        let variable = localVariable(named: qualifier) ?? file.declarations.first {
            $0.kind == .property && $0.name == qualifier && $0.enclosingSymbol.map(ownerNames.contains) == true
        }
        return types(named: variable.flatMap { facts.types[$0.range.offset] } ?? qualifier)
    }

    /// The nearest members with the reference's name, searching the receivers and then level by level the types
    /// they inherit from.
    private func members(of receivers: [SymbolDeclaration]) -> [SymbolDeclaration] {
        let candidates = visible(named: reference.name).filter(fitsReference)
        var level = receivers
        var visited: Set<String> = []
        while true {
            let names = Set(level.map(\.qualifiedName)).subtracting(visited)
            guard !names.isEmpty else { return [] }
            visited.formUnion(names)
            let members = candidates.filter { $0.enclosingSymbol.map(names.contains) == true }
            if !members.isEmpty { return members }
            level = level.filter { names.contains($0.qualifiedName) }.flatMap(\.conformances).flatMap(types)
        }
    }

    private func fitsReference(_ declaration: SymbolDeclaration) -> Bool {
        guard declaration.kind != .initializer else { return false }
        guard reference.kind == .call else { return true }
        guard declaration.kind == .method else { return false }
        guard let passed = facts.arity[reference.range.offset],
              let declared = resolver.table.files[declaration.filePath]?.java?.arity[declaration.range.offset]
        else { return true }
        return passed == declared
    }

    private func staticallyImported() -> [SymbolDeclaration] {
        visible(named: reference.name).filter { declaration in
            guard let owner = declaration.enclosingSymbol, declaration.modifiers.contains("static") else { return false }
            return file.imports.contains("\(owner).\(declaration.name)") || file.imports.contains("\(owner).*")
        }
    }
}

private extension JavaFileFacts {
    func scope(of declaration: SymbolDeclaration, contains offset: Int) -> Bool {
        declaration.range.offset <= offset && offset < scopeEnds[declaration.range.offset] ?? 0
    }
}
