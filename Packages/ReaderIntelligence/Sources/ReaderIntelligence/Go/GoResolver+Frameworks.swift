import Foundation

extension GoResolver: FrameworkResolver {
    var language: LanguageID { .go }

    func callSites(in file: FileIndexSnapshot) -> [CallSite] { file.go?.callSites ?? [] }

    func stringConstants(in file: FileIndexSnapshot) -> [StringConstant] { file.go?.stringConstants ?? [] }

    /// A field tag such as `gorm:"..."` is named by its key and stands for nothing in the code.
    func externalCallee(of call: CallSite, in file: FileIndexSnapshot) -> String? {
        if call.callee.hasPrefix("tag:") { return call.callee }
        return reference(at: call.calleeRange, in: file).flatMap { resolve($0, in: file).external?.dotted }
    }

    func declarations(fullNamed name: String) -> [SymbolDeclaration] {
        let (path, member) = GoSourceStore.split(name)
        guard let member, let package = graph.package(importedAnywhereAs: path) else { return [] }
        return graph.packages[package].files.flatMap { file in
            table.declarations.entries(named: SymbolTable.baseName(of: member), in: file).filter { $0.qualifiedName == member }
        }
    }

    func declarations(
        named name: String, kinds: [SymbolKind], at call: CallSite, in file: FileIndexSnapshot
    ) -> [SymbolDeclaration] {
        guard let package = graph.package(of: file.filePath) else { return [] }
        return declarations(named: name, in: package, from: file).filter { kinds.contains($0.kind) }
    }

    /// In a field's tag, a name is a field of the struct itself or of the struct that the field holds. In a call, it
    /// is a field of any struct, and those after a dot are fields of what it holds.
    func fields(named names: [String], at call: CallSite, in file: FileIndexSnapshot) -> [SymbolDeclaration] {
        guard let first = names.first else { return [] }
        if let decorated = call.decorates {
            guard let field = file.declarations.first(where: { $0.qualifiedName == decorated }) else { return [] }
            let owner = file.declarations.first { $0.qualifiedName == call.scope && $0.kind == .struct }
            // `foreignKey:OrderID,OrderLocale` names a key of two fields.
            return first.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { name in
                [owner, structure(heldBy: field)].compactMap { $0 }.unique.flatMap { fields(named: name, of: $0) }
            }.unique
        }
        var found = table.declarations[first].filter {
            // An association holds another struct of the workspace.
            $0.language == .go && $0.kind == .property && structure(heldBy: $0) != nil
        }
        for name in names.dropFirst() {
            found = found.compactMap(structure).unique.flatMap { fields(named: name, of: $0) }
        }
        return found
    }

    private func fields(named name: String, of owner: SymbolDeclaration) -> [SymbolDeclaration] {
        guard let file = table.files[owner.filePath] else { return [] }
        return members(named: name, of: .declared(owner, arguments: []), from: file, depth: 0).compactMap {
            if case .declaration(let declaration) = $0, declaration.kind == .property { declaration } else { nil }
        }
    }

    /// The struct in a field's type, through pointers, slices and maps.
    private func structure(heldBy field: SymbolDeclaration) -> SymbolDeclaration? {
        guard let site = site(of: field), let text = site.facts.types[field.range.offset],
              var type = type(from: text, at: site, depth: 0) else { return nil }
        for _ in 0..<Self.maxDepth {
            switch type {
            case .declared(let declaration, _):
                let made = underlying(type, depth: 0)
                if made == type || isStructure(type) { return isStructure(type) ? declaration : nil }
                type = made
            case .slice(let element?), .map(_, let element?): type = element
            default: return nil
            }
        }
        return nil
    }
}
