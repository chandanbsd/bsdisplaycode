import Foundation

/// Resolves Swift, C-family and Metal names by spelling, qualifier and enclosing scope. The indexers of these
/// languages record no types or imports to go further on, so names that remain equal are offered as candidates.
struct NameResolver: SymbolResolver {
    let table: SymbolTable

    func covers(_ language: LanguageID) -> Bool {
        [.swift, .objectiveC, .objectiveCpp, .c, .cpp, .metal].contains(language)
    }

    private func declarations(named name: String) -> [SymbolDeclaration] {
        table.declarations[name].filter { covers($0.language) }
    }

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution {
        let name = reference.name
        let all = declarations(named: name)
        // Extensions and prototypes are offered only when the definition is not in the workspace.
        let definitions = all.filter(\.isDefinition)
        let candidates = definitions.isEmpty ? all : definitions
        if let qualifier = reference.qualifier, !qualifier.isEmpty {
            let members = candidates.filter { declaration in
                guard let owner = declaration.enclosingSymbol else { return false }
                return owner == qualifier || owner.hasSuffix(".\(qualifier)")
            }
            if !members.isEmpty {
                return ReferenceResolution(members, ambiguity: "Multiple declarations match '\(qualifier).\(name)'.")
            }
        }
        if let scope = reference.enclosingSymbol {
            let siblings = candidates.filter { $0.enclosingSymbol == scope }
            if !siblings.isEmpty {
                return ReferenceResolution(siblings, ambiguity: "Multiple declarations of '\(name)' exist in '\(scope)'.")
            }
        }
        guard !candidates.isEmpty else {
            return .unresolved("No declaration for '\(name)' was found in the indexed workspace.")
        }
        return ReferenceResolution(candidates, ambiguity: "Found \(candidates.count) declarations named '\(name)'.")
    }

    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        declaration.conformances.flatMap { base in
            declarations(named: SymbolTable.baseName(of: base)).sorted(by: SymbolDeclaration.isOrderedBefore)
        }
    }

    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        table.subtypes[declaration.name].filter { $0.id != declaration.id && covers($0.language) }
    }

    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        let matches = declarations(named: call.name).filter { declaration in
            guard declaration.kind.isCallable, declaration.isDefinition else { return false }
            guard let qualifier = call.qualifier else { return true }
            return declaration.enclosingSymbol.map(SymbolTable.baseName) == qualifier
        }
        return matches.count == 1 ? matches[0] : nil
    }
}
