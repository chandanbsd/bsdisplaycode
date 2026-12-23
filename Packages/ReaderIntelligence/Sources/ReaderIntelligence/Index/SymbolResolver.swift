import Foundation

/// Decides what a name in one language refers to.
///
/// A resolver answers only what the indexed files establish. When several declarations fit it returns all of
/// them, and when none does it says why. It never picks one by guessing.
protocol SymbolResolver: Sendable {
    var table: SymbolTable { get }

    /// Whether this resolver answers for files in `language`.
    func covers(_ language: LanguageID) -> Bool

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution

    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration]
    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration]

    /// What a call runs, when that is established. Possible matches do not make a call edge.
    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration?

    /// The names a call to `declaration` can be written with.
    func callNames(for declaration: SymbolDeclaration) -> [String]
}

extension SymbolResolver {
    func callNames(for declaration: SymbolDeclaration) -> [String] { [declaration.name] }

    /// The references that lead to `declaration`, including those for which it is one of several candidates.
    func references(to declaration: SymbolDeclaration) -> [NavigationTarget] {
        table.references[declaration.name].filter { reference in
            guard reference.kind != .resourceLiteral, let file = coveredFile(at: reference.filePath) else { return false }
            return resolve(reference, in: file).outcome.targets.contains { $0.id == declaration.id }
        }
        .sorted(by: SymbolReference.isOrderedBefore)
        .map(NavigationTarget.init(reference:))
    }

    func typeHierarchy(for declaration: SymbolDeclaration) -> TypeHierarchy {
        TypeHierarchy(
            symbol: declaration,
            supertypes: supertypes(of: declaration).map { NavigationTarget(declaration: $0) },
            subtypes: subtypes(of: declaration).sorted(by: SymbolDeclaration.isOrderedBefore)
                .map { NavigationTarget(declaration: $0) }
        )
    }

    func callHierarchy(for declaration: SymbolDeclaration) -> CallHierarchy {
        let callers = callNames(for: declaration).flatMap { table.references[$0] }.filter { reference in
            guard reference.kind == .call, let file = coveredFile(at: reference.filePath) else { return false }
            return callee(of: reference, in: file)?.id == declaration.id
        }

        var callees: [SymbolDeclaration] = []
        if let file = table.files[declaration.filePath] {
            var seen: Set<String> = []
            callees = file.references
                .filter { $0.kind == .call && $0.enclosingSymbol == declaration.qualifiedName }
                .compactMap { callee(of: $0, in: file) }
                .filter { seen.insert($0.id).inserted }
        }
        return CallHierarchy(
            symbol: declaration,
            callers: callers.sorted(by: SymbolReference.isOrderedBefore).map(NavigationTarget.init(caller:)),
            callees: callees.map { NavigationTarget(declaration: $0) }
        )
    }

    private func coveredFile(at path: String) -> FileIndexSnapshot? {
        table.files[path].flatMap { covers($0.language) ? $0 : nil }
    }
}
