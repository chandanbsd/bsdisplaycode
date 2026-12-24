import Foundation

// What the arguments of calls say, for framework rules and for macros that declare something.
extension ElixirIndexer {
    private static let maxLiteralLength = 100
    private static let maxListItems = 40

    /// Records a call when it has an argument that a rule can read.
    mutating func recordCall(
        name index: Int, receiver: String?, arguments: [Range<Int>], block: Int?, isPiped: Bool, limit: Int
    ) {
        guard readsBodies else { return }
        let shift = isPiped ? 1 : 0
        let readable = arguments.enumerated().flatMap { readArgument($1, at: $0 + shift) }
        guard !readable.isEmpty else { return }
        let body = block.map { start in
            let end = list.close(of: start, limit: limit)
            return SourceRange(
                offset: list.offset(start), length: max(0, list.offset(end) - list.offset(start)), line: list[start].range.line,
                column: list[start].range.column
            )
        }
        facts.callSites.append(CallSite(
            callee: receiver.map { "\($0).\(list.text(index))" } ?? list.text(index), calleeRange: list[index].range,
            scope: enclosingSymbol ?? "", arguments: readable, argumentCount: arguments.count + shift, body: body
        ))
    }

    /// The names and literals of one argument. Each item of a list is an argument of its own, in the same place.
    private func readArgument(_ part: Range<Int>, at position: Int) -> [CallArgument] {
        let isKeyed = list.kind(part.lowerBound) == .key
        let label = isKeyed ? list.text(part.lowerBound) : nil
        // `plug :guard when action in [:show]`
        let end = list.firstIndex(in: part) { list.isAt($0, "when") } ?? part.upperBound
        let value = (isKeyed ? part.lowerBound + 1 : part.lowerBound)..<end
        guard !value.isEmpty else { return [] }
        func literal(_ found: (value: String, range: SourceRange)) -> CallArgument {
            CallArgument(index: position, label: label, kind: .string, value: found.value, range: found.range)
        }
        if let found = self.literal(in: value) { return [literal(found)] }
        if value.count == 1, list.kind(value.lowerBound) == .alias {
            let range = list[value.lowerBound].range
            return [CallArgument(index: position, label: label, kind: .name, value: list.text(value.lowerBound), range: range, segments: [range])]
        }
        if list.isAt(value.lowerBound, "[") {
            let end = list.close(of: value.lowerBound, limit: value.upperBound)
            return list.arguments(value.lowerBound + 1..<max(value.lowerBound + 1, end)).prefix(Self.maxListItems).compactMap { item in
                list.kind(item.lowerBound) == .key
                    ? literal((list.text(item.lowerBound), list[item.lowerBound].range)) : self.literal(in: item).map(literal)
            }
        }
        // `&Orders.total/1`
        if list.isAt(value.lowerBound, "&"), list.kind(value.upperBound - 1) == .number, value.count >= 4 {
            let name = value.upperBound - 3
            guard list.kind(name) == .identifier else { return [] }
            let written = (value.lowerBound + 1...name).map(list.text).joined()
            return [CallArgument(index: position, label: label, kind: .name, value: written, range: list[name].range, segments: [list[name].range])]
        }
        return []
    }

    /// The atom or string that an expression is, or that a tuple such as `{:get, id}` starts with.
    func literal(in range: Range<Int>) -> (value: String, range: SourceRange)? {
        guard !range.isEmpty else { return nil }
        if range.count > 1 {
            let isTuple = list.isAt(range.lowerBound, "{") && list.close(of: range.lowerBound, limit: range.upperBound) + 1 == range.upperBound
            guard isTuple, let first = list.arguments(range.lowerBound + 1..<range.upperBound - 1).first, first.count == 1 else { return nil }
            return literal(in: first)
        }
        let token = list[range.lowerBound]
        guard token.range.length <= Self.maxLiteralLength else { return nil }
        switch token.kind {
        case .atom: return (token.text, token.range)
        case .string where token.text.hasPrefix("\"") && !token.contents.isEmpty: return (token.contents, token.range)
        default: return nil
        }
    }

    // MARK: - Macros that declare

    /// Fields of schemas, values given to templates, embedded templates and tests are declared by calls.
    mutating func declareByMacro(_ name: String, at index: Int, arguments: [Range<Int>], block: Int?) {
        guard quotedIn == nil else { return }
        let first = arguments.first
        let call = index..<max(index + 1, arguments.last?.upperBound ?? index + 1)
        switch name {
        case _ where isInSchema && ElixirNames.schemaFields.contains(name):
            guard let first, list.kind(first.lowerBound) == .atom else { return }
            declare(list.text(first.lowerBound), as: .property, at: first.lowerBound, signature: call)
        case "schema":
            guard let first, let table = literal(in: first) else { return }
            facts.stringConstants.append(StringConstant(scope: module, name: name, value: table.value, range: table.range))
        case "attr", "slot":
            guard let first, list.kind(first.lowerBound) == .atom else { return }
            addAssign(first.lowerBound, isDeclared: true)
        case _ where ElixirNames.assigning.contains(name):
            for argument in arguments.prefix(2) where list.kind(argument.lowerBound) == .atom { addAssign(argument.lowerBound) }
            for argument in arguments where list.kind(argument.lowerBound) == .key { addAssign(argument.lowerBound) }
        case "render":
            // `render(conn, :show, order: order)`
            guard let template = arguments.prefix(2).compactMap({ literal(in: $0) }).first else { return }
            let name = String(template.value.prefix { $0 != "." })
            for argument in arguments {
                if list.kind(argument.lowerBound) == .key {
                    addAssign(argument.lowerBound, template: name)
                } else if list.isAt(argument.lowerBound, "%"), list.isAt(argument.lowerBound + 1, "{") {
                    let end = list.close(of: argument.lowerBound + 1, limit: argument.upperBound)
                    for part in list.arguments(argument.lowerBound + 2..<max(argument.lowerBound + 2, end))
                    where list.kind(part.lowerBound) == .key {
                        addAssign(part.lowerBound, template: name)
                    }
                }
            }
        case "embed_templates":
            guard let first, let pattern = literal(in: first) else { return }
            facts.templates.append(ElixirFileFacts.TemplatePattern(module: module, pattern: pattern.value))
        case "test", "describe", "property":
            guard block != nil, let first, list.kind(first.lowerBound) == .string else { return }
            declare(list[first.lowerBound].contents, as: .function, at: first.lowerBound, signature: call)
        default:
            return
        }
    }

    private mutating func addAssign(_ index: Int, isDeclared: Bool = false, template: String? = nil) {
        facts.assigns.append(ElixirFileFacts.Assign(
            name: list.text(index), range: list[index].range, isDeclared: isDeclared, template: template
        ))
    }

    /// Binds the names of a query for as long as its call goes on.
    mutating func bindQueryNames(in arguments: [Range<Int>]) {
        boundNames = []
        for argument in arguments {
            let start = list.kind(argument.lowerBound) == .key ? argument.lowerBound + 1 : argument.lowerBound
            // `o in Order`, whose rows are orders.
            if list.kind(start) == .identifier, list.isAt(start + 1, "in"), start + 1 < argument.upperBound {
                let isModule = list.kind(start + 2) == .alias && start + 3 >= argument.upperBound
                bind(start, type: isModule ? expand(list.text(start + 2)) : nil)
            }
            // `[o, customer: c]`, alone or in front of `in`
            guard list.isAt(start, "[") else { continue }
            let end = list.close(of: start, limit: argument.upperBound)
            guard end + 1 == argument.upperBound || list.isAt(end + 1, "in") else { continue }
            let items = list.arguments(start + 1..<max(start + 1, end))
            let names = items.map { item in
                item.lowerBound + 1 == item.upperBound || list.kind(item.lowerBound) == .key && item.count == 2 ? item.upperBound - 1 : nil
            }
            guard names.allSatisfy({ $0.map { list.kind($0) == .identifier || list.isAt($0, "...") } ?? false }) else { continue }
            for case let name? in names where list.kind(name) == .identifier { bind(name) }
        }
    }
}
