import Foundation

// Questions about a library's own source, which is indexed apart from the workspace.
extension GoResolver {
    /// What a name in a package leads to, with the steps after it: `Server.Close`, or `Get()#0.Body`.
    func entities(inLibrary text: String, directory: String) -> [Entity] {
        guard let package = graph.package(inDirectory: directory), let expression = GoExpression(text),
              case .name(let name) = expression.base,
              let file = graph.packages[package].files.first.flatMap({ table.files[$0] }) else { return [] }
        let declared = declarations(named: name, in: package, from: file).map(Entity.declaration)
        guard case .member(let member)? = expression.steps.last, let first = declared.first else { return declared }

        let site = Site(file: file, offset: 0)
        var steps = expression.steps.dropLast()
        var type = value(of: first, at: site, depth: 0)
        if steps.first == .call, isType(first) { steps = steps.dropFirst() }
        for step in steps { type = type.flatMap { self.type(after: step, on: $0, from: file, depth: 1) } }
        return type.map { members(named: member, of: $0, from: file, depth: 1) } ?? []
    }

    /// The file where a library's package is described.
    func packageTarget(inDirectory directory: String) -> NavigationTarget? {
        graph.package(inDirectory: directory).flatMap { target(.package($0)) }
    }
}
