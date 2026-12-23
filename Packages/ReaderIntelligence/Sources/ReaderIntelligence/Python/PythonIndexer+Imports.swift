import Foundation

// `import` and `from ... import` statements.
extension PythonIndexer {
    /// `import a.b as c, d`.
    mutating func readImport(_ tokens: [PythonToken]) {
        for part in tokens.splitAtCommas(from: 1, to: tokens.count) {
            let (names, alias) = Self.splitAlias(part)
            guard let top = names.first else { continue }
            addModuleReferences(names, level: 0)
            let bound = alias ?? top
            imports.append(PythonImport(
                localName: bound.text, module: names.map(\.text).joined(separator: "."), bindsTopLevelOnly: alias == nil,
                range: bound.range, scope: scope.qualifiedName
            ))
        }
    }

    /// `from ..package import member as alias, other`.
    mutating func readFromImport(_ tokens: [PythonToken]) {
        let dots = tokens.dropFirst().prefix { $0.isPunctuation(".") || $0.isPunctuation("...") }
        let level = dots.reduce(0) { $0 + $1.text.count }
        guard let keyword = tokens.firstIndex(where: { $0.isKeyword("import") }) else { return }
        let moduleNames = tokens[..<keyword].dropFirst(1 + dots.count).filter { Self.isName($0) }
        let module = moduleNames.map(\.text).joined(separator: ".")
        let source = String(repeating: ".", count: level) + module
        addModuleReferences(moduleNames, level: level)

        var members = Array(tokens[(keyword + 1)...])
        if members.first?.isPunctuation("(") == true {
            members.removeFirst()
            if members.last?.isPunctuation(")") == true { members.removeLast() }
        }
        for part in members.splitAtCommas(from: 0, to: members.count) {
            let (names, alias) = Self.splitAlias(part)
            if let star = part.first, star.isPunctuation("*") {
                imports.append(PythonImport(
                    localName: nil, module: module, level: level, isStar: true, range: star.range,
                    scope: scope.qualifiedName
                ))
            } else if let member = names.first {
                references.append(SymbolReference(
                    name: member.text, filePath: path, range: member.range, enclosingSymbol: enclosingSymbol,
                    kind: .importModule, qualifier: source.isEmpty ? nil : source
                ))
                let bound = alias ?? member
                imports.append(PythonImport(
                    localName: bound.text, module: module, level: level, member: member.text, range: bound.range,
                    scope: scope.qualifiedName, memberRange: member.range
                ))
            }
        }
    }

    /// Records each name of a dotted module, qualified by what comes before it.
    private mutating func addModuleReferences(_ names: [PythonToken], level: Int) {
        let dots = String(repeating: ".", count: level)
        for (index, name) in names.enumerated() {
            let qualifier = dots + names[..<index].map(\.text).joined(separator: ".")
            references.append(SymbolReference(
                name: name.text, filePath: path, range: name.range, enclosingSymbol: enclosingSymbol, kind: .importModule,
                qualifier: qualifier.isEmpty ? nil : qualifier
            ))
        }
        if level == 0, let top = names.first, !topLevelImports.contains(top.text) { topLevelImports.append(top.text) }
    }

    /// Splits `a.b as c` into its names and alias.
    private static func splitAlias(_ part: [PythonToken]) -> (names: [PythonToken], alias: PythonToken?) {
        let keyword = part.firstIndex { $0.isKeyword("as") } ?? part.count
        return (part[..<keyword].filter(isName), part.dropFirst(keyword + 1).first)
    }

    /// `match` and `type` are valid module names that the lexer may color as keywords.
    private static func isName(_ token: PythonToken) -> Bool {
        token.kind == .identifier || token.kind == .keyword
    }
}
