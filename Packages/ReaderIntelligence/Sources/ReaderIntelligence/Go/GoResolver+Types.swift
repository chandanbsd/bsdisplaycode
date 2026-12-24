import Foundation

// The types of values, as far as the source writes them down, and the members of those types.
extension GoResolver {
    indirect enum TypeValue: Hashable {
        case declared(SymbolDeclaration, arguments: [TypeValue?])
        /// A type of another package, by its full name, or a builtin one such as `builtin.error`.
        case external(String)
        /// What something outside the workspace gives, as the name and the steps that `GoExpression` reads:
        /// `net/http.Get()#0`. Its type is written in source that is not here.
        case unseen(String)
        case slice(TypeValue?)
        case map(key: TypeValue?, value: TypeValue?)
        case channel(TypeValue?)
        case function(results: [TypeValue?])
        case tuple([TypeValue?])
        /// An unnamed struct, whose fields are declared in a scope of a file.
        case fields(file: String, scope: String)
        /// A struct without a name, by the offset of its brace in a file.
        case unnamed(file: String, offset: Int)
        /// A name that stands for a package, so `.` leads into it.
        case package(Entity)
        /// A type parameter, known by its constraint.
        case parameter(TypeValue?)
    }

    typealias Substitutions = [String: TypeValue]

    func name(of type: TypeValue) -> String {
        switch type {
        case .declared(let declaration, _): declaration.name
        case .external(let name), .unseen(let name): name
        case .slice: "slice"
        case .map: "map"
        case .channel: "channel"
        case .function, .tuple: "function result"
        case .fields(_, let scope): scope
        case .unnamed: "struct"
        case .package(.externalPackage(let path)): path
        case .package: "package"
        case .parameter: "type parameter"
        }
    }

    /// Whether the type has fields, so `Name: value` in its literal names one.
    func isStructure(_ type: TypeValue) -> Bool {
        switch type {
        case .declared(let declaration, _): table.files[declaration.filePath]?.go?.types[declaration.range.offset]?.hasPrefix("struct:") == true
        case .fields, .unnamed: true
        case .external(let name): !name.hasPrefix("builtin.")
        default: false
        }
    }

    // MARK: - Written types

    func type(from text: String, at site: Site, _ substitutions: Substitutions = [:], depth: Int) -> TypeValue? {
        guard depth < Self.maxDepth, let shape = GoTypeText(text)?.shape else { return nil }
        func part(_ text: String) -> TypeValue? { type(from: text, at: site, substitutions, depth: depth + 1) }
        switch shape {
        case .slice(let element): return .slice(part(element))
        case .map(let key, let value): return .map(key: part(key), value: part(value))
        case .channel(let element): return .channel(part(element))
        case .function(_, let results): return .function(results: results.map(part))
        case .tuple(let parts): return .tuple(parts.map(part))
        case .fields(let scope): return .fields(file: site.file.filePath, scope: scope)
        case .unnamed(let offset): return .unnamed(file: site.file.filePath, offset: offset)
        case .named(let package, let name, let arguments):
            if package == nil, let type = substitutions[name] { return type }
            let found = package.map { package in
                lookup(package, at: site).lazy.compactMap { member(name, ofPackage: $0, from: site.file) }.first ?? []
            } ?? lookup(name, at: site)
            return found.first.flatMap { type(for: $0, arguments: arguments.map(part), at: site, depth: depth + 1) }
        }
    }

    private func type(for entity: Entity, arguments: [TypeValue?], at site: Site, depth: Int) -> TypeValue? {
        switch entity {
        case .declaration(let declaration) where declaration.kind == .typeAlias:
            return definition(of: declaration, arguments, depth: depth)
        case .declaration(let declaration) where declaration.kind.isType:
            return .declared(declaration, arguments: arguments)
        case .local(let binding, _) where binding.kind == .typeParameter:
            return .parameter(binding.type.flatMap { type(from: $0, at: site.at(binding.range.offset), depth: depth + 1) })
        case .external(let name):
            return .external(name)
        default:
            return nil
        }
    }

    /// What a type is defined as, with its type parameters replaced.
    private func definition(of declaration: SymbolDeclaration, _ arguments: [TypeValue?], depth: Int) -> TypeValue? {
        guard let site = site(of: declaration), let text = site.facts.types[declaration.range.offset] else { return nil }
        return type(from: text, at: site, substitutions(for: declaration, arguments), depth: depth + 1)
    }

    private func substitutions(for declaration: SymbolDeclaration, _ arguments: [TypeValue?]) -> Substitutions {
        let names = table.files[declaration.filePath]?.go?.typeParameters[declaration.range.offset] ?? []
        return Dictionary(zip(names, arguments).compactMap { name, type in type.map { (name, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Expressions

    func type(of expression: GoExpression, at site: Site, depth: Int) -> TypeValue? {
        guard depth < Self.maxDepth else { return nil }
        var current: TypeValue?
        var steps = expression.steps[...]
        switch expression.base {
        case .value(let text):
            current = type(from: text, at: site, depth: depth + 1)
        case .name(let name):
            guard let entity = lookup(name, at: site).first else { return nil }
            current = value(of: entity, at: site, depth: depth + 1)
            // Calling a type converts to it, and calling a builtin function gives a builtin value.
            if steps.first == .call, isType(entity) { steps = steps.dropFirst() }
        }
        for step in steps {
            guard let type = current else { return nil }
            current = self.type(after: step, on: type, from: site.file, depth: depth + 1)
        }
        return current
    }

    private func isType(_ entity: Entity) -> Bool {
        switch entity {
        case .declaration(let declaration): declaration.kind.isType || declaration.kind == .typeAlias
        case .local(let binding, _): binding.kind == .typeParameter
        case .external(let name): name.hasPrefix("builtin.") && GoBuiltins.types.contains(String(name.dropFirst(8)))
        case .package, .externalPackage: false
        }
    }

    /// The type of what a name stands for.
    private func value(of entity: Entity, at site: Site, depth: Int) -> TypeValue? {
        switch entity {
        case .package, .externalPackage:
            return .package(entity)
        case .local(let binding, _):
            // What a name is bound to is read where the name is not yet visible, so `x := x.Next()` ends.
            let origin = site.at(binding.range.offset)
            if binding.kind == .typeParameter { return type(for: entity, arguments: [], at: site, depth: depth) }
            if let written = binding.type { return type(from: written, at: site, depth: depth + 1) }
            return binding.value.flatMap(GoExpression.init).flatMap { type(of: $0, at: origin, depth: depth + 1) }
        case .declaration(let declaration):
            return type(of: declaration, [:], depth: depth + 1)
        case .external(let name):
            return isType(entity) ? .external(name) : .unseen(name)
        }
    }

    /// The type of a declared name: of a variable or field, or the signature of a function.
    private func type(of declaration: SymbolDeclaration, _ substitutions: Substitutions, depth: Int) -> TypeValue? {
        guard depth < Self.maxDepth, let site = site(of: declaration) else { return nil }
        if declaration.kind.isType || declaration.kind == .typeAlias {
            return type(for: .declaration(declaration), arguments: [], at: site, depth: depth + 1)
        }
        if let text = site.facts.types[declaration.range.offset] { return type(from: text, at: site, substitutions, depth: depth + 1) }
        return site.facts.values[declaration.range.offset].flatMap(GoExpression.init)
            .flatMap { type(of: $0, at: site, depth: depth + 1) }
    }

    /// The steps after a name outside the workspace are kept with it, unless a pack says what a function returns.
    private func type(after step: GoExpression.Step, onUnseen name: String) -> TypeValue {
        switch step {
        case .member(let member): .unseen("\(name).\(member)")
        case .call: results.type(returnedBy: name, in: .go).map(TypeValue.external) ?? .unseen("\(name)()")
        case .indexed: .unseen("\(name)[]")
        case .result(let index): .unseen("\(name)#\(index)")
        case .ranged(let index): .unseen("\(name)@\(index)")
        case .received: .unseen("\(name)<-")
        }
    }

    private func type(after step: GoExpression.Step, on type: TypeValue, from file: FileIndexSnapshot, depth: Int) -> TypeValue? {
        guard depth < Self.maxDepth else { return nil }
        if case .unseen(let name) = type { return self.type(after: step, onUnseen: name) }
        switch step {
        case .member(let name):
            if case .package(let package) = type {
                guard let entity = member(name, ofPackage: package, from: file)?.first else { return nil }
                if case .external(let path) = entity { return .unseen(path) }
                return value(of: entity, at: Site(file: file, offset: 0), depth: depth + 1)
            }
            let found = members(named: name, of: type, from: file, depth: depth + 1)
            guard found.count == 1 else { return nil }
            switch found[0] {
            case .declaration(let declaration):
                return self.type(of: declaration, memberSubstitutions(declaration, on: type), depth: depth + 1)
            case .external(let path):
                return .unseen(path)
            case .local(let field, let path):
                guard let source = table.files[path], let text = field.type else { return nil }
                return self.type(from: text, at: Site(file: source, offset: field.range.offset), depth: depth + 1)
            default:
                return nil
            }
        case .call:
            guard case .function(let results) = underlying(type, depth: depth + 1) else {
                // `orders.Order(x)` and `Status(x)` convert to a type.
                if case .declared = type { return type }
                return nil
            }
            return results.count > 1 ? .tuple(results) : results.first ?? nil
        case .result(let index):
            guard case .tuple(let parts) = type else { return index == 0 ? type : nil }
            return parts.indices.contains(index) ? parts[index] : nil
        case .indexed:
            return switch underlying(type, depth: depth + 1) {
            case .slice(let element): element
            case .map(_, let value): value
            // `Page[Order]` before a call or literal names the same function or type.
            default: type
            }
        case .ranged(let index):
            return switch underlying(type, depth: depth + 1) {
            case .slice(let element): index == 1 ? element : nil
            case .map(let key, let value): index == 0 ? key : value
            case .channel(let element): index == 0 ? element : nil
            default: nil
            }
        case .received:
            guard case .channel(let element) = underlying(type, depth: depth + 1) else { return nil }
            return element
        }
    }

    /// What a defined type is made of: the slice behind `type Orders []Order`.
    func underlying(_ type: TypeValue, depth: Int) -> TypeValue {
        guard depth < Self.maxDepth, case .declared(let declaration, let arguments) = type,
              let definition = definition(of: declaration, arguments, depth: depth + 1) else { return type }
        return underlying(definition, depth: depth + 1)
    }

    /// The type arguments of the receiver, under the names that a member's own declaration gives them.
    private func memberSubstitutions(_ member: SymbolDeclaration, on type: TypeValue) -> Substitutions {
        guard case .declared(let owner, let arguments) = type, !arguments.isEmpty else { return [:] }
        guard member.kind == .method, let facts = table.files[member.filePath]?.go else {
            return substitutions(for: owner, arguments)
        }
        // `func (p *Page[R]) Head()` can name the parameter as it likes.
        let names = facts.bindings.filter { binding in
            binding.kind == .typeParameter && binding.isVisible(at: member.range.offset) && binding.range.offset < member.range.offset
        }.map(\.name)
        return Dictionary(zip(names, arguments).compactMap { name, type in type.map { (name, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Members

    /// Fields and methods with a name, at the least depth of embedding that has any, as Go chooses them.
    func members(named name: String, of type: TypeValue, from file: FileIndexSnapshot, depth: Int) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        // By declaration, since a generic type can embed itself with ever longer arguments.
        var visited: Set<String> = []
        var level = [type]
        while !level.isEmpty {
            level = level.filter { type in
                if case .declared(let declaration, _) = type { visited.insert(declaration.id).inserted } else { true }
            }
            var found: [Entity] = []
            var outside: [Entity] = []
            for type in level {
                switch type {
                case .declared(let owner, _): found += ownMembers(named: name, of: owner, from: file).map(Entity.declaration)
                case .fields(let path, let scope):
                    found += table.declarations.entries(named: name, in: path).filter { $0.enclosingSymbol == scope }.map(Entity.declaration)
                case .unnamed(let path, let offset):
                    found += (table.files[path]?.go?.bindings ?? []).filter {
                        $0.kind == .field && $0.visibleFrom == offset && $0.name == name
                    }.map { .local($0, file: path) }
                case .unseen(let path):
                    outside.append(.external("\(path).\(name)"))
                case .external(let path) where !path.hasPrefix("builtin.") || path == "builtin.error":
                    if name.first?.isUppercase == true { outside.append(.external("\(path).\(name)")) }
                default: break
                }
            }
            if !found.isEmpty { return found.unique }
            let next = level.flatMap { embeddedTypes(of: $0, depth: depth + 1) }
            // An embedded type from outside may have the name, unless something of the workspace does further down.
            if next.isEmpty || !outside.isEmpty { return outside.count == 1 ? outside : [] }
            level = next
        }
        return []
    }

    private func ownMembers(named name: String, of owner: SymbolDeclaration, from file: FileIndexSnapshot) -> [SymbolDeclaration] {
        let package = graph.package(of: owner.filePath)
        let isExported = name.first?.isUppercase == true
        guard isExported || package == graph.package(of: file.filePath) || graph.package(of: file.filePath) == nil else { return [] }
        // Methods can be in any file of the type's package.
        let files = package.map { graph.packages[$0].files } ?? [owner.filePath]
        let isTest = file.filePath.hasSuffix("_test.go")
        return files.filter { isTest || !$0.hasSuffix("_test.go") }.flatMap { path in
            table.declarations.entries(named: name, in: path).filter {
                $0.enclosingSymbol == owner.qualifiedName && ($0.kind == .method || $0.filePath == owner.filePath)
            }
        }
    }

    /// The types whose members a type has as its own: those it embeds, and the fields of what it is defined as.
    private func embeddedTypes(of type: TypeValue, depth: Int) -> [TypeValue] {
        switch type {
        case .declared(let owner, let arguments):
            guard let site = site(of: owner), let text = site.facts.types[owner.range.offset] else { return [] }
            let substitutions = substitutions(for: owner, arguments)
            guard text.hasPrefix("struct:") else {
                // `type Store sql.DB` has the fields of `sql.DB`, and not its methods.
                return self.type(from: text, at: site, substitutions, depth: depth + 1).map { [$0] } ?? []
            }
            return owner.conformances.compactMap { self.type(from: $0, at: site, substitutions, depth: depth + 1) }
        case .parameter(let constraint):
            return constraint.map { [$0] } ?? []
        default:
            return []
        }
    }
}
