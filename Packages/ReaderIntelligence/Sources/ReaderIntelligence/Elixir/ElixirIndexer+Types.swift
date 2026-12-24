import Foundation

// The types in `@spec`, `@callback` and `@type`.
extension ElixirIndexer {
    /// `name(argument, …) :: result when variable: type`
    mutating func readSpecification(_ range: Range<Int>, isCallback: Bool) {
        let index = range.lowerBound
        guard list.kind(index) == .identifier else { return readTypes(range, variables: []) }
        let hasArguments = list.hasArguments(index)
        let parameters = hasArguments ? index + 2..<list.close(of: index + 1, limit: range.upperBound) : index + 1..<index + 1
        let arity = list.arguments(parameters).count
        if isCallback {
            facts.arities[list.offset(index)] = [arity, arity]
            declare(
                list.text(index), qualifiedName: "\(module).\(list.text(index))/\(arity)", as: .method, at: index, signature: range,
                modifiers: [Self.callbackModifier]
            )
        } else {
            refer(to: list.text(index), at: list[index].range, as: .call, arity: arity)
        }
        let guardIndex = list.firstIndex(in: range) { list.isAt($0, "when") } ?? range.upperBound
        let variables = Set((guardIndex..<range.upperBound).filter { list.kind($0) == .key }.map(list.text))
        readTypes(index + 1..<range.upperBound, variables: variables)
    }

    /// `name(parameter) :: definition`
    mutating func readTypeDeclaration(_ range: Range<Int>, signature: Range<Int>, isPrivate: Bool) {
        let index = range.lowerBound
        guard list.kind(index) == .identifier else { return readTypes(range, variables: []) }
        let parameters = list.hasArguments(index) ? index + 2..<list.close(of: index + 1, limit: range.upperBound) : index + 1..<index + 1
        let arity = list.arguments(parameters).count
        facts.arities[list.offset(index)] = [arity, arity]
        declare(
            list.text(index), as: .typeAlias, at: index, signature: signature, modifiers: isPrivate ? [Self.privateModifier] : []
        )
        let variables = Set(parameters.filter { list.kind($0) == .identifier }.map(list.text))
        readTypes(parameters.upperBound..<range.upperBound, variables: variables)
    }

    /// The struct whose braces an index is right inside.
    private func structure(around index: Int, in range: Range<Int>) -> String? {
        let open = (range.lowerBound..<index).last { list.isAt($0, "{") && list.close(of: $0, limit: range.upperBound) > index }
        guard let open, list.isAt(open - 2, "%") else { return nil }
        return list.kind(open - 1) == .alias || list.text(open - 1) == "__MODULE__" ? expand(list.text(open - 1)) : nil
    }

    private mutating func readTypes(_ range: Range<Int>, variables: Set<String>) {
        guard readsBodies else { return }
        var index = range.lowerBound
        while index < range.upperBound {
            defer { index += 1 }
            switch list.kind(index) {
            case .alias?:
                let name = referToModule(at: index)
                guard list.isAt(index + 1, "."), list.kind(index + 2) == .identifier, index + 2 < range.upperBound else { continue }
                refer(to: list.text(index + 2), at: list[index + 2].range, as: .typeReference, qualifier: Self.typePrefix + name)
                index += 2
            case .key? where list.isAt(index - 1, "{") || list.isAt(index - 1, ","):
                // `%Order{total: integer}`
                guard let structure = structure(around: index, in: range) else { continue }
                refer(to: list.text(index), at: list[index].range, as: .memberAccess, qualifier: Self.structPrefix + structure)
            case .atom?:
                // `:queue.queue()` is a type of an Erlang module.
                if list.isAt(index + 1, "."), list.kind(index + 2) == .identifier, !list[index + 1].hasSpaceBefore { index += 2 }
            case .attribute?:
                refer(to: list.text(index), at: list[index].range, as: .identifier, qualifier: Self.attributeQualifier)
            case .identifier?:
                let name = list.text(index)
                // `name :: type` names an argument for people only.
                let isLabel = list.isAt(index + 1, "::")
                guard !isLabel, !variables.contains(name), name != "__MODULE__", !name.hasPrefix("_"), !list.isAt(index - 1, ".") else { continue }
                if ElixirNames.types.contains(name), !declarations.contains(where: { $0.kind == .typeAlias && $0.name == name }) { continue }
                refer(to: name, at: list[index].range, as: .typeReference, qualifier: Self.typePrefix)
            default:
                continue
            }
        }
    }
}
