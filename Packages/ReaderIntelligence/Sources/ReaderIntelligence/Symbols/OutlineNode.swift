import Foundation

/// A declaration in a file outline, with the declarations nested in it.
public struct OutlineNode: Identifiable, Hashable, Sendable {
    public let declaration: SymbolDeclaration
    public let children: [OutlineNode]

    public var id: String { declaration.id }

    /// Nests declarations by the symbol that encloses them. Extensions and overloads can share a name, so a
    /// member belongs to the nearest declaration before it that has its enclosing name.
    static func outline(of declarations: [SymbolDeclaration]) -> [OutlineNode] {
        let ordered = declarations.sorted { $0.range.offset < $1.range.offset }
        var membersByOwner: [String: [SymbolDeclaration]] = [:]
        var roots: [SymbolDeclaration] = []
        var latestID: [String: String] = [:]
        for declaration in ordered {
            if let owner = declaration.enclosingSymbol.flatMap({ latestID[$0] }) {
                membersByOwner[owner, default: []].append(declaration)
            } else {
                roots.append(declaration)
            }
            latestID[declaration.qualifiedName] = declaration.id
        }

        // Members come after their owner, so building from the end finds every child already built.
        var nodes: [String: OutlineNode] = [:]
        for declaration in ordered.reversed() {
            let children = (membersByOwner[declaration.id] ?? []).compactMap { nodes[$0.id] }
            nodes[declaration.id] = OutlineNode(declaration: declaration, children: children)
        }
        return roots.compactMap { nodes[$0.id] }
    }
}
