import Foundation

// The types of values, as far as the source writes them down, and the members of those types.
extension RustResolver {
    /// A type with what is known of its arguments.
    indirect enum TypeValue: Hashable {
        case declared(SymbolDeclaration, arguments: [TypeValue?])
        /// A type parameter or `impl Trait`, known by its bounds.
        case bounded([TypeValue])
        case primitive(String)
        case slice(TypeValue?)
        case tuple([TypeValue?])
        case external(String, arguments: [TypeValue?])
        /// What something outside the workspace gives, as an expression that `RustExpression` reads:
        /// `std::env::args().skip()`. Its type is written in source that is not here.
        case unseen(String)

        var arguments: [TypeValue?] {
            switch self {
            case .declared(_, let arguments), .external(_, let arguments), .tuple(let arguments): arguments
            case .slice(let element): [element]
            case .bounded, .primitive, .unseen: []
            }
        }
    }

    /// What the type parameters of a declaration stand for, and `Self`.
    typealias Substitutions = [String: TypeValue]

    struct Member {
        let declaration: SymbolDeclaration
        let substitutions: Substitutions
    }

    struct Members {
        var found: [Member] = []
        /// The full name of the member when its type is outside the workspace.
        var external: String?
        /// Whether what was found is established, and not only possible.
        var isCertain = true
    }

    struct Implementation {
        let declaration: SymbolDeclaration
        let facts: RustFileFacts.Implementation
    }

    func name(of type: TypeValue) -> String {
        switch type {
        case .declared(let declaration, _): declaration.name
        case .bounded(let bounds): bounds.map(name).joined(separator: " + ")
        case .primitive(let name): name
        case .slice: "slice"
        case .tuple: "tuple"
        case .external(let path, _), .unseen(let path): path
        }
    }

    // MARK: - Written types

    func type(from text: String, at site: Site, _ substitutions: Substitutions = [:], depth: Int) -> TypeValue? {
        guard depth < Self.maxDepth else { return nil }
        let bounds = RustTypeText.split(text, at: "+")
        if bounds.count > 1 {
            let types = bounds.compactMap { type(from: $0, at: site, substitutions, depth: depth + 1) }
            return types.isEmpty ? nil : .bounded(types)
        }
        func argument(_ text: String) -> TypeValue? { type(from: text, at: site, substitutions, depth: depth + 1) }
        switch RustTypeText(text)?.shape {
        case .slice(let element)?:
            return .slice(argument(element))
        case .tuple(let parts)?:
            return .tuple(parts.map(argument))
        case .path(let path, let arguments)?:
            if path.count == 1, let type = substitutions[path[0]] { return type }
            if path == ["Self"] { return selfType(at: site, depth: depth + 1) }
            let found = entities(at: path, .type, from: site, depth: depth + 1)
            // With `use std::str`, the type `str` is still the primitive one and not the module.
            if path.count == 1, RustStandardNames.primitives.contains(path[0]), found.allSatisfy({ $0.declaration == nil }) {
                return .primitive(path[0])
            }
            guard found.count == 1 else { return nil }
            switch found[0] {
            case .declaration(let declaration) where declaration.kind == .typeAlias:
                let names = table.files[declaration.filePath]?.rust?.typeParameters[declaration.range.offset] ?? []
                return declaredType(of: declaration, Self.pair(names, arguments.map(argument)), depth: depth + 1)
            case .declaration(let declaration) where declaration.kind.isType:
                return .declared(declaration, arguments: arguments.map(argument))
            case .local(let binding, _):
                return binding.type.flatMap { type(from: $0, at: site, substitutions, depth: depth + 1) }
            case .primitive(let name):
                return .primitive(name)
            case .external(let path):
                return .external(path, arguments: arguments.map(argument))
            default:
                return nil
            }
        case nil:
            return nil
        }
    }

    /// What a field, constant or alias is, or what a function returns.
    func declaredType(
        of declaration: SymbolDeclaration, _ substitutions: Substitutions = [:], depth: Int
    ) -> TypeValue? {
        guard let site = site(of: declaration), let text = site.facts.types[declaration.range.offset] else { return nil }
        return type(from: text, at: site, substitutions, depth: depth + 1)
    }

    /// The type that `Self` and `self` stand for: that of the `impl` block, or the trait around the code.
    func selfType(at site: Site, depth: Int) -> TypeValue? {
        guard depth < Self.maxDepth else { return nil }
        let block = site.facts.implementations.filter { $0.contains(site.offset) }.max { $0.start < $1.start }
        if let block {
            let outside = Site(file: site.file, scope: block.scope, offset: site.offset)
            return type(from: block.target, at: outside, depth: depth + 1)
        }
        var scope = site.scope
        while !scope.isEmpty {
            let owner = table.declarations.entries(named: SymbolTable.baseName(of: scope), in: site.file.filePath)
                .first { $0.qualifiedName == scope && $0.kind.isType }
            if let owner { return .declared(owner, arguments: []) }
            scope = scope.range(of: "::", options: .backwards).map { String(scope[..<$0.lowerBound]) } ?? ""
        }
        return nil
    }

    private static func pair(_ names: [String], _ types: [TypeValue?]) -> Substitutions {
        Dictionary(zip(names, types).compactMap { name, type in type.map { (name, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Expressions

    func type(of expression: RustExpression, at site: Site, depth: Int) -> TypeValue? {
        guard depth < Self.maxDepth, var type = type(of: expression.base, at: site, depth: depth + 1) else { return nil }
        for step in expression.steps {
            guard let next = self.type(after: step, on: type, at: site, depth: depth + 1) else { return nil }
            type = next
        }
        return type
    }

    private func type(of base: RustExpression.Base, at site: Site, depth: Int) -> TypeValue? {
        switch base {
        case .value(let text):
            return text == "String" ? .external("std::string::String", arguments: []) : type(from: text, at: site, depth: depth)
        case .path(["self"]):
            return selfType(at: site, depth: depth)
        case .path(let path):
            return entities(at: path, .any, from: site, depth: depth).single.flatMap { valueType(of: $0, at: site, depth: depth) }
        case .literal(let path):
            // A literal names a struct or a variant with fields.
            guard case .declaration(let declaration)? = entities(at: path, .any, from: site, depth: depth).single else {
                return nil
            }
            return declaration.kind == .enumCase || declaration.kind.isType
                ? .declared(declaration, arguments: []) : declaredType(of: declaration, depth: depth)
        case .call(let path):
            return entities(at: path, .call, from: site, depth: depth).single.flatMap {
                resultType(of: $0, path: path, at: site, depth: depth)
            }
        }
    }

    func valueType(of entity: Entity, at site: Site, depth: Int) -> TypeValue? {
        switch entity {
        case .local(let binding, _):
            let origin = site.at(binding.range.offset)
            if let type = binding.type { return self.type(from: type, at: site, depth: depth + 1) }
            // What a name is bound to is read where the name is not yet visible, so `let x = x.trim()` ends.
            return binding.value.flatMap(RustExpression.init).flatMap { type(of: $0, at: origin, depth: depth + 1) }
        case .declaration(let declaration):
            switch declaration.kind {
            case .struct: return .declared(declaration, arguments: [])
            case .enumCase: return enumeration(of: declaration)
            case .variable, .property: return declaredType(of: declaration, depth: depth + 1)
            default: return nil
            }
        default:
            return nil
        }
    }

    /// What calling a function gives, or the type that a constructor makes.
    func resultType(of entity: Entity, path: [String], at site: Site, depth: Int) -> TypeValue? {
        switch entity {
        case .declaration(let declaration):
            switch declaration.kind {
            case .struct: return .declared(declaration, arguments: [])
            case .enumCase: return enumeration(of: declaration)
            case .function, .method:
                let owner = path.count > 1 ? type(from: path.dropLast().joined(separator: "::"), at: site, depth: depth + 1) : nil
                return declaredType(of: declaration, owner.map { ["Self": $0] } ?? [:], depth: depth + 1)
            default: return nil
            }
        case .external(let function):
            // A constructor that a trait provides, such as a derived `default`, makes the type it is called on.
            let name = path.last ?? ""
            if path.count > 1, function == RustStandardNames.traitMethods[name], RustStandardNames.constructors.contains(name) {
                return type(from: path.dropLast().joined(separator: "::"), at: site, depth: depth + 1)
            }
            return externalResult(of: function)
        default:
            return nil
        }
    }

    /// The type that calling something outside the workspace gives, or the call itself when it is not known here.
    private func externalResult(of function: String) -> TypeValue {
        if let type = results.type(returnedBy: function, in: .rust) { return .external(type, arguments: []) }
        let name = SymbolTable.baseName(of: function)
        let owner = String(function.dropLast(name.count + 2))
        guard function.hasPrefix("std::"), RustStandardNames.constructors.contains(name),
              SymbolTable.baseName(of: owner).first?.isUppercase == true else { return .unseen("\(function)()") }
        return .external(owner, arguments: [])
    }

    private func enumeration(of variant: SymbolDeclaration) -> TypeValue? {
        table.declarations.entries(named: SymbolTable.baseName(of: variant.enclosingSymbol ?? ""), in: variant.filePath)
            .first { $0.qualifiedName == variant.enclosingSymbol && $0.kind == .enum }.map { .declared($0, arguments: []) }
    }

    /// The steps after something outside the workspace are kept with it.
    private func type(after step: RustExpression.Step, onUnseen value: String) -> TypeValue? {
        switch step {
        case .field(let name): .unseen("\(value).\(name)")
        case .method(let name): .unseen("\(value).\(name)()")
        case .indexed: .unseen("\(value)[]")
        case .iterated: .unseen("\(value)*")
        case .unwrap: .unseen("\(value)?")
        case .failure: .unseen("\(value)!")
        case .awaited: .unseen("\(value)^")
        case .payload: nil
        }
    }

    func type(after step: RustExpression.Step, on type: TypeValue, at site: Site, depth: Int) -> TypeValue? {
        if case .unseen(let value) = type { return self.type(after: step, onUnseen: value) }
        let value = pointee(of: type)
        switch step {
        case .field(let name):
            if let index = Int(name) { return payload(index, of: value, depth: depth) }
            return members(named: name, of: type, isCall: false, depth: depth).found.single.flatMap {
                declaredType(of: $0.declaration, $0.substitutions, depth: depth)
            }
        case .method(let name):
            return methodResult(name, on: type, depth: depth)
        case .indexed:
            guard case .external(let path, let arguments) = value else { return value.arguments.first ?? nil }
            let isMap = RustStandardNames.maps.contains(SymbolTable.baseName(of: path))
            return isMap ? arguments.dropFirst().first ?? nil : arguments.first ?? nil
        case .iterated:
            return element(of: value, depth: depth)
        case .unwrap:
            return isOptional(value) ? value.arguments.first ?? nil : type
        case .failure:
            return value.arguments.count > 1 ? value.arguments[1] : nil
        case .awaited:
            // An `async` function is written with the type it gives in the end. Other futures say it as `Output`.
            guard case .declared(let declaration, let arguments) = value else { return type }
            let future = implementations(of: declaration).first {
                ["Future", "IntoFuture"].contains($0.facts.trait.map(SymbolTable.baseName))
            }
            guard let future else { return type }
            return members(named: "Output", in: future, arguments, substitutions(for: declaration, arguments)).first.flatMap {
                declaredType(of: $0.declaration, $0.substitutions, depth: depth)
            }
        case .payload(let path, let index):
            guard case .declaration(let declaration)? = entities(at: path, .call, from: site, depth: depth).single else {
                // `State(state): State<App>` takes the one value out of a wrapper this reader cannot see into.
                return index == 0 && value.arguments.count == 1 ? value.arguments[0] : nil
            }
            return payload(index, of: .declared(declaration, arguments: value.arguments), depth: depth)
        }
    }

    /// What a pointer such as `Arc` points to.
    private func pointee(of type: TypeValue) -> TypeValue {
        guard case .external(let path, let arguments) = type,
              RustStandardNames.pointers.contains(SymbolTable.baseName(of: path)),
              let content = arguments.last ?? nil else { return type }
        return pointee(of: content)
    }

    private func isOptional(_ type: TypeValue) -> Bool {
        switch type {
        case .external(let path, _): RustStandardNames.optionals.contains(SymbolTable.baseName(of: path))
        // In the standard library's own source, they are declared like any other type.
        case .declared(let declaration, _): declaration.kind == .enum && RustStandardNames.optionals.contains(declaration.name)
        default: false
        }
    }

    private func payload(_ index: Int, of type: TypeValue, depth: Int) -> TypeValue? {
        switch type {
        case .tuple(let parts):
            return parts.indices.contains(index) ? parts[index] : nil
        case .declared(let declaration, let arguments):
            guard let site = site(of: declaration), let payload = site.facts.payloads[declaration.range.offset],
                  payload.indices.contains(index) else { return nil }
            // A variant uses the type parameters of its enum.
            let owner = declaration.kind == .enumCase
                ? table.declarations.entries(named: SymbolTable.baseName(of: site.scope), in: declaration.filePath)
                    .first { $0.qualifiedName == site.scope } : declaration
            let names = owner.flatMap { site.facts.typeParameters[$0.range.offset] } ?? []
            return self.type(from: payload[index], at: site, Self.pair(names, arguments), depth: depth + 1)
        case .external(_, let arguments):
            return index == 0 && arguments.count == 1 ? arguments[0] : nil
        default:
            return nil
        }
    }

    private func element(of type: TypeValue, depth: Int) -> TypeValue? {
        switch type {
        case .slice(let element):
            return element
        case .external(let path, let arguments):
            let isMap = RustStandardNames.maps.contains(SymbolTable.baseName(of: path)) && arguments.count >= 2
            return isMap ? .tuple(Array(arguments.prefix(2))) : arguments.first ?? nil
        case .bounded(let bounds):
            return bounds.lazy.compactMap { self.element(of: $0, depth: depth + 1) }.first
        case .unseen(let value):
            return .unseen("\(value)*")
        case .declared:
            // An iterator of the workspace says what it gives.
            return members(named: "Item", of: type, isCall: nil, depth: depth + 1).found.first.flatMap {
                declaredType(of: $0.declaration, $0.substitutions, depth: depth + 1)
            }
        case .primitive, .tuple:
            return nil
        }
    }

    private func methodResult(_ name: String, on type: TypeValue, depth: Int) -> TypeValue? {
        let members = members(named: name, of: type, isCall: true, depth: depth)
        if let member = members.found.single {
            return declaredType(of: member.declaration, member.substitutions, depth: depth)
        }
        guard members.found.isEmpty else { return nil }
        if let known = standardResult(name, on: type) { return known }
        // What a container gives depends on what it holds, which its own source does not say.
        guard members.isCertain, !type.arguments.contains(where: { $0 != nil }) else { return nil }
        return members.external.map(externalResult)
    }

    /// What the methods of the standard library's containers give back.
    private func standardResult(_ name: String, on type: TypeValue) -> TypeValue? {
        if ["clone", "to_owned"].contains(name) { return type }
        if name == "to_string" { return .external("std::string::String", arguments: []) }
        let value = pointee(of: type)
        guard case .external(let path, let arguments) = value else {
            if case .slice(let element) = value, RustStandardNames.selectingMethods.contains(name) { return .optional(element) }
            return RustStandardNames.transparentMethods.contains(name) || RustStandardNames.unwrappingMethods.contains(name) ? value : nil
        }
        let base = SymbolTable.baseName(of: path)
        if RustStandardNames.unwrappingMethods.contains(name) {
            return RustStandardNames.optionals.contains(base) ? arguments.first ?? nil : value
        }
        if RustStandardNames.cells.contains(base), RustStandardNames.openingMethods.contains(name) { return arguments.first ?? nil }
        if RustStandardNames.maps.contains(base), arguments.count >= 2 {
            if RustStandardNames.selectingMethods.contains(name) { return .optional(arguments[1]) }
            if name == "values" || name == "values_mut" || name == "into_values" { return .slice(arguments[1]) }
            if name == "keys" || name == "into_keys" { return .slice(arguments[0]) }
        }
        guard !arguments.isEmpty else { return nil }
        if RustStandardNames.selectingMethods.contains(name), !RustStandardNames.optionals.contains(base) {
            return .optional(arguments[0])
        }
        return RustStandardNames.transparentMethods.contains(name) ? value : nil
    }

    // MARK: - Members

    /// The members of a type with a name: its own, then those of its traits, then those of what it points to.
    ///
    /// - Parameter isCall: Whether the name is called, or `nil` when it follows `::` and can be anything.
    func members(named name: String, of type: TypeValue, isCall: Bool?, depth: Int) -> Members {
        guard depth < Self.maxDepth else { return Members() }
        switch type {
        case .declared(let declaration, let arguments):
            return members(named: name, of: declaration, arguments, isCall: isCall, depth: depth + 1)
        case .bounded(let bounds):
            let all = bounds.map { members(named: name, of: $0, isCall: isCall, depth: depth + 1) }
            return Members(found: all.flatMap(\.found), external: all.count == 1 ? all[0].external : nil)
        case .primitive(let primitive):
            return extensionMembers(named: name, of: primitive, otherwise: "std::primitive::\(primitive)::\(name)")
        case .slice:
            return extensionMembers(named: name, of: "[]", otherwise: "std::primitive::slice::\(name)")
        case .tuple:
            return Members()
        case .unseen(let value):
            let extensions = extensionMethods(named: name) { _ in true }
            return extensions.isEmpty ? Members(external: "\(value).\(name)")
                : Members(found: extensions.map { Member(declaration: $0, substitutions: [:]) }, isCertain: false)
        case .external(let path, let arguments):
            let base = SymbolTable.baseName(of: path)
            if RustStandardNames.pointers.contains(base), let content = arguments.last ?? nil {
                let inner = members(named: name, of: content, isCall: isCall, depth: depth + 1)
                if !inner.found.isEmpty || inner.external?.hasPrefix("std::primitive::") == true { return inner }
            }
            return extensionMembers(named: name, of: base, otherwise: "\(path)::\(name)")
        }
    }

    private func members(
        named name: String, of owner: SymbolDeclaration, _ arguments: [TypeValue?], isCall: Bool?, depth: Int
    ) -> Members {
        let substitutions = substitutions(for: owner, arguments)
        let blocks = owner.kind == .protocol ? [] : implementations(of: owner)
        let found = fitting(
            ownMembers(named: name, of: owner, substitutions)
                + blocks.flatMap { members(named: name, in: $0, arguments, substitutions) }, isCall: isCall
        )
        if !found.isEmpty { return Members(found: found) }

        // What a trait provides itself: the traits this one extends, or those the type implements.
        let traits = owner.kind == .protocol ? supertraits(of: owner, depth: depth) : blocks.compactMap { block in
            guard let trait = block.facts.trait, let site = site(of: block.declaration) else { return nil }
            return type(from: trait, at: site, depth: depth + 1)
        }
        let provided = inheritedMembers(named: name, from: traits, isCall: isCall, depth: depth)
        if !provided.isEmpty {
            return Members(found: provided.map {
                Member(declaration: $0.declaration, substitutions: $0.substitutions.merging(substitutions) { $1 })
            })
        }
        if let target = dereferenced(blocks, arguments, substitutions, depth: depth + 1) {
            let members = members(named: name, of: target, isCall: isCall, depth: depth + 1)
            if !members.found.isEmpty || members.external != nil { return members }
        }
        let blanket = extensionMethods(named: name) { $0.blanket == .everyType }
        if !blanket.isEmpty { return Members(found: blanket.map { Member(declaration: $0, substitutions: substitutions) }) }
        if let method = RustStandardNames.traitMethods[name] { return Members(external: method) }
        let possible = extensionMethods(named: name) { $0.blanket == .withinBounds }
        if !possible.isEmpty {
            return Members(found: possible.map { Member(declaration: $0, substitutions: substitutions) }, isCertain: false)
        }
        // The one trait from outside may provide the method, or something this reader cannot see does.
        let outside = traits.compactMap { if case .external(let path, _) = $0 { path } else { nil } }.unique
            .filter { !RustStandardNames.closedTraits.contains(SymbolTable.baseName(of: $0)) }
        return Members(external: outside.count == 1 ? "\(outside[0])::\(name)" : nil, isCertain: false)
    }

    private func substitutions(for owner: SymbolDeclaration, _ arguments: [TypeValue?]) -> Substitutions {
        let parameters = table.files[owner.filePath]?.rust?.typeParameters[owner.range.offset] ?? []
        var substitutions = Self.pair(parameters, arguments)
        substitutions["Self"] = .declared(owner, arguments: arguments)
        return substitutions
    }

    private func ownMembers(named name: String, of owner: SymbolDeclaration, _ substitutions: Substitutions) -> [Member] {
        table.declarations.entries(named: name, in: owner.filePath)
            .filter { $0.enclosingSymbol == owner.qualifiedName && isMember($0, of: owner) }
            .map { Member(declaration: $0, substitutions: substitutions) }
    }

    /// The members used the way the source uses the name, or all of them when none is.
    private func fitting(_ members: [Member], isCall: Bool?) -> [Member] {
        guard let isCall else { return members }
        let fitting = members.filter { $0.declaration.kind.isInvoked == isCall }
        return fitting.isEmpty ? members : fitting
    }

    private func supertraits(of trait: SymbolDeclaration, depth: Int) -> [TypeValue] {
        guard let site = site(of: trait) else { return [] }
        return trait.conformances.compactMap { type(from: $0, at: site, depth: depth + 1) }
    }

    /// Searches traits level by level, visiting each once, since traits can extend each other many times over.
    private func inheritedMembers(named name: String, from traits: [TypeValue], isCall: Bool?, depth: Int) -> [Member] {
        var visited: Set<String> = []
        var level = traits
        while !level.isEmpty {
            var next: [TypeValue] = []
            var found: [Member] = []
            for case .declared(let trait, let arguments) in level
            where trait.kind == .protocol && visited.insert(trait.id).inserted {
                found += ownMembers(named: name, of: trait, substitutions(for: trait, arguments))
                next += supertraits(of: trait, depth: depth)
            }
            if !found.isEmpty { return fitting(found, isCall: isCall) }
            level = next
        }
        return []
    }

    /// Whether a declaration written in a scope of the owner's name is the owner's. Members of `impl` blocks have
    /// the same scope, and are found by their block.
    private func isMember(_ declaration: SymbolDeclaration, of owner: SymbolDeclaration) -> Bool {
        block(around: declaration) == nil && declaration.range.offset > owner.range.offset
    }

    func block(around declaration: SymbolDeclaration) -> RustFileFacts.Implementation? {
        (table.files[declaration.filePath]?.rust?.implementations ?? [])
            .filter { $0.contains(declaration.range.offset) }.max { $0.start < $1.start }
    }

    private func members(
        named name: String, in block: Implementation, _ arguments: [TypeValue?], _ substitutions: Substitutions
    ) -> [Member] {
        table.declarations.entries(named: name, in: block.declaration.filePath).filter {
            $0.enclosingSymbol == block.declaration.qualifiedName && $0.kind != .extension
                && self.block(around: $0) == block.facts
        }.map { declaration in
            var substitutions = substitutions
            // `impl<T> Page<T>` gives the type's first argument the name `T`.
            if case .path(_, let targets)? = RustTypeText(block.facts.target)?.shape {
                for (target, argument) in zip(targets, arguments) where block.facts.typeParameters.contains(target) {
                    substitutions[target] = argument
                }
            }
            return Member(declaration: declaration, substitutions: substitutions)
        }
    }

    /// The `impl` blocks whose type is this declaration, wherever they are.
    func implementations(of owner: SymbolDeclaration) -> [Implementation] {
        table.declarations[owner.name].filter { $0.kind == .extension && $0.language == .rust }.compactMap { declaration in
            guard let site = site(of: declaration), let facts = block(around: declaration),
                  case .path(let path, _)? = RustTypeText(facts.target)?.shape,
                  let type = type(from: path.joined(separator: "::"), at: site, depth: 1),
                  case .declared(let target, _) = type, target.id == owner.id else { return nil }
            return Implementation(declaration: declaration, facts: facts)
        }
    }

    /// The `Target` of a type that implements `Deref`.
    private func dereferenced(
        _ blocks: [Implementation], _ arguments: [TypeValue?], _ substitutions: Substitutions, depth: Int
    ) -> TypeValue? {
        guard let block = blocks.first(where: { $0.facts.trait.map(SymbolTable.baseName) == "Deref" }),
              let target = members(named: "Target", in: block, arguments, substitutions).first else { return nil }
        return declaredType(of: target.declaration, target.substitutions, depth: depth + 1)
    }

    /// A method that a trait of the workspace adds to a type from outside it, or the type's own.
    private func extensionMembers(named name: String, of type: String, otherwise external: String) -> Members {
        let certain = extensionMethods(named: name) { block in
            block.blanket == .everyType || SymbolTable.baseName(of: block.target) == type || (type == "[]" && block.target.hasPrefix("["))
        }
        if !certain.isEmpty { return Members(found: certain.map { Member(declaration: $0, substitutions: [:]) }) }
        // The type's own method outranks one that it may have through a trait.
        return Members(external: external)
    }

    /// Methods that traits of the workspace declare and that some implementation gives to a type from outside it.
    private func extensionMethods(
        named name: String, where fits: (RustFileFacts.Implementation) -> Bool
    ) -> [SymbolDeclaration] {
        table.declarations[name].filter { declaration in
            guard declaration.language == .rust, declaration.kind == .method, let owner = declaration.enclosingSymbol else {
                return false
            }
            return table.declarations.entries(named: SymbolTable.baseName(of: owner), in: declaration.filePath).contains { trait in
                trait.kind == .protocol && trait.qualifiedName == owner && table.subtypes[trait.name].contains { candidate in
                    guard candidate.kind == .extension, let block = block(around: candidate) else { return false }
                    return fits(block) && (block.blanket != nil || !isDeclared(block, at: candidate))
                }
            }
        }
    }

    /// Whether an `impl` block is for a type of the workspace.
    private func isDeclared(_ block: RustFileFacts.Implementation, at declaration: SymbolDeclaration) -> Bool {
        guard let site = site(of: declaration), case .path(let path, _)? = RustTypeText(block.target)?.shape else { return false }
        return entities(at: path, .type, from: site, depth: 1).contains { $0.declaration != nil }
    }
}

private extension RustResolver.TypeValue {
    static func optional(_ content: RustResolver.TypeValue?) -> RustResolver.TypeValue {
        .external("std::option::Option", arguments: [content])
    }
}

private extension SymbolKind {
    /// Whether a member is used by calling it. A field that holds a function is called through parentheses.
    var isInvoked: Bool { self == .method || self == .function }
}

extension Array {
    /// The element, when there is exactly one.
    var single: Element? { count == 1 ? first : nil }
}
