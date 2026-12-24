import Foundation

extension RustResolver: FrameworkResolver {
    var language: LanguageID { .rust }

    func callSites(in file: FileIndexSnapshot) -> [CallSite] { file.rust?.callSites ?? [] }

    func stringConstants(in file: FileIndexSnapshot) -> [StringConstant] { [] }

    func declarations(fullNamed name: String) -> [SymbolDeclaration] {
        let path = name.components(separatedBy: "::")
        return entities(inLibrary: path, crate: path.first).compactMap(\.declaration)
    }

    /// A path in a string, such as `#[serde(with = "crate::timestamps")]`, is looked up like one in code.
    func declarations(
        named name: String, kinds: [SymbolKind], at call: CallSite, in file: FileIndexSnapshot
    ) -> [SymbolDeclaration] {
        // The attribute of a field is in the scope of its type, whose items are not visible by name.
        let site = Site(file: file, scope: call.scope, offset: call.calleeRange.offset)
        let path = name.prefix { $0 != "<" }.components(separatedBy: "::")
        return entities(at: path, .any, from: site, depth: 0).flatMap { entity -> [SymbolDeclaration] in
            switch entity {
            case .declaration(let declaration): [declaration]
            case .module(let index): moduleDeclarations(index)
            default: []
            }
        }
        .filter { kinds.contains($0.kind) }
    }

    /// The `mod` items that declare a module.
    private func moduleDeclarations(_ index: Int) -> [SymbolDeclaration] {
        let module = graph.modules[index]
        guard let parent = module.parent.map({ graph.modules[$0] }) else { return [] }
        return table.declarations.entries(named: module.name, in: parent.file).filter {
            $0.kind == .module && ($0.enclosingSymbol ?? "") == parent.scope
        }
    }
}
