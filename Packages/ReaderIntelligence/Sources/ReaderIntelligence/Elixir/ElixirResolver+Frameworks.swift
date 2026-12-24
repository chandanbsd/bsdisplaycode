import Foundation

extension ElixirResolver: FrameworkResolver {
    var language: LanguageID { .elixir }

    func callSites(in file: FileIndexSnapshot) -> [CallSite] { file.elixir?.callSites ?? [] }

    func stringConstants(in file: FileIndexSnapshot) -> [StringConstant] { file.elixir?.stringConstants ?? [] }

    /// A name can come from any of several modules that are used, and the rules say which of them has it.
    func callee(of call: CallSite, in file: FileIndexSnapshot, among names: Set<String>) -> String? {
        // The clauses of functions and the attributes of templates are named by what they are.
        if call.callee.hasPrefix("def:") || call.callee.hasPrefix("attribute:") { return names.contains(call.callee) ? call.callee : nil }
        guard let reference = reference(at: call.calleeRange, in: file) else { return nil }
        // Resolving is the slow part, so a call whose last name no rule has is left out first.
        guard names.contains(where: { SymbolTable.baseName(of: $0) == reference.name }) else { return nil }
        let resolution = resolve(reference, in: file)
        if let external = resolution.external {
            return external.dotted.split(separator: "|").lazy.map { ElixirNames.withoutArity(String($0)) }.first(where: names.contains)
        }
        // The framework itself can be in the workspace, as in a folder with its dependencies.
        guard case .resolved(let target) = resolution.outcome, let declaration = table.declaration(for: target) else { return nil }
        let name = ElixirNames.withoutArity(declaration.qualifiedName)
        return names.contains(name) ? name : nil
    }

    func members(named name: String, of module: NavigationTarget) -> [SymbolDeclaration] {
        guard let declaration = table.declaration(for: module) else { return [] }
        return functions(named: name, arity: nil, in: declaration.qualifiedName, from: declaration.filePath).filter { $0.filePath == declaration.filePath }
    }

    /// The events of a template are handled by its module.
    func labelFiles(for file: FileIndexSnapshot) -> [FileIndexSnapshot] {
        [graph.templateHomes[file.filePath].flatMap { table.files[$0.file] } ?? file]
    }

    func pathPrefix(of call: CallSite, in file: FileIndexSnapshot) -> String {
        results.prefix(at: call.calleeRange.offset, in: file, resolver: self).path
    }

    /// A function that is named by an atom, such as in `plug :authenticate`.
    func declarations(
        named name: String, kinds: [SymbolKind], at call: CallSite, in file: FileIndexSnapshot
    ) -> [SymbolDeclaration] {
        let site = site(at: call.calleeRange.offset, in: file)
        let own = site.module.map { functions(named: name, arity: nil, in: $0, from: file.filePath) } ?? []
        let found = own.isEmpty ? directives(at: site).filter { $0.kind == .import }.flatMap { functions(named: name, arity: nil, in: $0.module, from: file.filePath) } : own
        return found.unique.filter { kinds.contains($0.kind) }
    }

    /// The fields of the module's own struct come first, as in `cast(order, params, [:total])`. Elsewhere any struct can be
    /// meant, as in `Repo.preload(order, [:items])`.
    func fields(named names: [String], at call: CallSite, in file: FileIndexSnapshot) -> [SymbolDeclaration] {
        guard let name = names.first else { return [] }
        let found = table.declarations[name].filter { $0.kind == .property && $0.language == .elixir }
        let module = site(at: call.calleeRange.offset, in: file).module
        let own = found.filter { $0.enclosingSymbol == module }
        return own.isEmpty ? found : own
    }
}
