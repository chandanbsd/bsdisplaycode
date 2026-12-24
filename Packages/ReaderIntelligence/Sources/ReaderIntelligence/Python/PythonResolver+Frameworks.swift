import Foundation

extension PythonResolver: FrameworkResolver {
    var language: LanguageID { .python }

    func callSites(in file: FileIndexSnapshot) -> [CallSite] { file.python?.callSites ?? [] }

    func stringConstants(in file: FileIndexSnapshot) -> [StringConstant] { file.python?.stringConstants ?? [] }

    /// `Order`, `shop.Order` and `shop.models.Order` name a declaration by its app and module.
    func declarations(
        named name: String, kinds: [SymbolKind], at call: CallSite, in file: FileIndexSnapshot
    ) -> [SymbolDeclaration] {
        let parts = name.split(separator: ".").map(String.init)
        guard let last = parts.last, last != "self" else { return [] }
        let namesType = kinds.contains(where: \.isType)
        let candidates = table.declarations[last].filter { declaration in
            declaration.language == .python && declaration.enclosingSymbol == nil
                && (declaration.kind.isType ? namesType : kinds.contains(declaration.kind))
        }
        let qualifiers = parts.dropLast()
        guard qualifiers.isEmpty else {
            return candidates.filter { Self.path($0.filePath, passesThrough: qualifiers) }
        }
        let inSameFile = candidates.filter { $0.filePath == file.filePath }
        return inSameFile.isEmpty ? candidates : inSameFile
    }

    /// Whether every name appears among a module's folders and file name, in order.
    private static func path(_ path: String, passesThrough names: ArraySlice<String>) -> Bool {
        var remaining = names
        for component in moduleStem(path).split(separator: "/") where remaining.first == String(component) {
            remaining = remaining.dropFirst()
        }
        return remaining.isEmpty
    }

    func modules(named name: String, from path: String) -> [NavigationTarget] {
        moduleEntities(dotted: name, level: 0, from: path, absoluteFallback: false).compactMap { entity in
            guard case .module(let path) = entity else { return nil }
            return Self.moduleTarget(path)
        }
    }
}
