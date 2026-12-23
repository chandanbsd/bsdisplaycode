import Foundation

extension PythonResolver {
    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        Array(linearize(declaration).classes.dropFirst())
    }

    /// Classes are filed under the last name of each base, which another class can share, so each candidate's
    /// base is resolved before it counts.
    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        table.subtypes[declaration.name].filter { candidate in
            candidate.language == .python && candidate.id != declaration.id
                && supertypes(of: candidate).contains { $0.id == declaration.id }
        }
    }

    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        guard case .resolved(let target) = resolve(call, in: file).outcome,
              let declaration = table.declaration(for: target) else { return nil }
        // Calling a class constructs it, so what runs is its `__init__`.
        guard declaration.kind.isType else { return declaration }
        return table.files[declaration.filePath]?.declarations.first {
            $0.kind == .initializer && $0.enclosingSymbol == declaration.qualifiedName
        } ?? declaration
    }

    /// An `__init__` is called by its class's name.
    func callNames(for declaration: SymbolDeclaration) -> [String] {
        guard declaration.kind == .initializer, let owner = declaration.enclosingSymbol else { return [declaration.name] }
        return [declaration.name, SymbolTable.baseName(of: owner)]
    }
}
