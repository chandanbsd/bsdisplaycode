import Foundation

/// Follows Lua names through local variables, modules, tables, metatables and annotated classes. It reads only index
/// data: nothing is run.
///
/// Lua does not write down what a parameter holds, so its members are candidates unless an annotation says the type.
struct LuaResolver: SymbolResolver {
    private static let maxDepth = 14
    /// How many values one lookup looks into. Code can refer to itself in circles.
    private static let maxVisits = 400

    let table: SymbolTable
    let graph: LuaModuleGraph
    /// What the functions of frameworks return.
    let results: FrameworkResults

    func covers(_ language: LanguageID) -> Bool { language == .lua }

    /// What a value is, as far as the code says.
    private enum Shape: Hashable {
        /// A table by its key in `LuaFileFacts.members`, and its file unless it is global.
        case table(String, file: String)
        case annotated(String)
        case function(Int, file: String)
        case string
        /// Something outside the workspace, such as `string` or `lapis.Application`.
        case external(String)
    }

    /// Where a member is set, with the values it can have.
    private struct Found {
        let file: String
        let name: String
        let range: SourceRange
        let values: [LuaExpression]
        let types: [String]
        /// The key of the table that it is itself.
        let key: String?
        let isFunction: Bool
    }

    private final class Search {
        var visits = 0
        var seen: Set<String> = []
    }

    // MARK: - Resolving

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution {
        let path = file.filePath
        switch reference.kind {
        case .importModule:
            let files = graph.files(ofModule: reference.name, from: path)
            guard !files.isEmpty else { return external(reference.name, reference.name) }
            return resolution(of: files.map { NavigationTarget(file: $0) }, named: reference.name)
        case .resourceLiteral:
            let files = graph.files(atPath: reference.name)
            return files.isEmpty ? .unresolved("The app shows no file '\(reference.name)' in this workspace.")
                : resolution(of: files.map { NavigationTarget(file: $0) }, named: reference.name)
        default: break
        }
        guard let qualifier = reference.qualifier else { return resolveGlobal(reference.name) }
        if qualifier.hasPrefix(LuaIndexer.localPrefix) {
            return Int(qualifier.dropFirst()).map { resolveLocal(at: $0, in: file) } ?? .unresolved("This name leads nowhere.")
        }
        return resolveMember(reference, of: LuaExpression(qualifier), in: path)
    }

    private func resolution(of targets: [NavigationTarget], named name: String) -> ReferenceResolution {
        ReferenceResolution(outcome: targets.count == 1
            ? .resolved(targets[0]) : .ambiguous(targets, reason: "Several places in the workspace match '\(name)'."))
    }

    private func external(_ dotted: String, _ name: String) -> ReferenceResolution {
        ReferenceResolution(
            outcome: .unresolved(reason: "'\(name)' is not set in this workspace. The program or a library it uses may provide it."),
            external: ExternalSymbolReference(language: .lua, dotted: dotted)
        )
    }

    private func resolveGlobal(_ name: String) -> ReferenceResolution {
        let found = found(in: graph.globals["G"] ?? [], named: name, key: "G")
        return found.isEmpty ? external(name, name) : resolution(of: found.map(target), named: name)
    }

    private func resolveLocal(at offset: Int, in file: FileIndexSnapshot) -> ReferenceResolution {
        guard let binding = file.lua?.bindings[offset] else { return .unresolved("This name leads nowhere.") }
        // `self` is the table that the method belongs to.
        if binding.name == "self", offset < 0, let owner = binding.values.first {
            switch owner.base {
            case .local(let offset) where owner.steps.isEmpty: return resolveLocal(at: offset, in: file)
            case .global(let name) where owner.steps.isEmpty: return resolveGlobal(name)
            default: break
            }
        }
        return ReferenceResolution(outcome: .resolved(target(
            Found(file: file.filePath, name: binding.name, range: binding.range, values: [], types: [], key: nil, isFunction: false)
        )))
    }

    private func resolveMember(_ reference: SymbolReference, of receiver: LuaExpression?, in path: String) -> ReferenceResolution {
        let search = Search()
        let shapes = receiver.map { self.shapes(of: $0, in: path, depth: 0, search) } ?? []
        var found = members(named: reference.name, of: shapes, depth: 0, search)
        // An assignment leads to where the field is first set, and not to itself.
        let others = found.filter { $0.file != path || $0.range.offset != reference.range.offset }
        if !others.isEmpty { found = others }
        if !found.isEmpty { return resolution(of: found.map(target).unique, named: reference.name) }
        for shape in shapes {
            switch shape {
            case .external(let name): return external("\(name).\(reference.name)", reference.name)
            case .string: return external("string.\(reference.name)", reference.name)
            default: continue
            }
        }
        // Tests often set `ngx` or `vim` to a stand-in, which does not have everything.
        if case .global(let root)? = receiver?.base, LuaDocumentation.covers(root), receiver?.steps.contains(.call) == false {
            let names = (receiver?.steps ?? []).compactMap { if case .member(let name) = $0 { name } else { nil } }
            return external(([root] + names + [reference.name]).joined(separator: "."), reference.name)
        }
        // Any table can be meant. One that is only used inside its own function has no name to offer.
        let candidates = table.declarations[reference.name].filter { declaration in
            declaration.language == .lua && declaration.enclosingSymbol != nil
                && (reference.kind != .call || declaration.kind == .function || declaration.kind == .method)
        }
        guard !candidates.isEmpty else {
            if reference.kind == .call, LuaDocumentation.stringMethods.contains(reference.name) {
                return external("string.\(reference.name)", reference.name)
            }
            return .unresolved("Nothing in the code says what the value before '\(reference.name)' is.")
        }
        return ReferenceResolution(outcome: .ambiguous(
            candidates.sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) },
            reason: "The code does not say what the value before '\(reference.name)' is. These tables have such a field."
        ))
    }

    private func target(_ found: Found) -> NavigationTarget {
        let declaration = table.declarations.entries(named: found.name, in: found.file).first { $0.range.offset == found.range.offset }
        if let declaration { return NavigationTarget(declaration: declaration) }
        return NavigationTarget(
            id: "local:\(found.file):\(found.range.offset)", title: found.name, subtitle: "\(found.file):\(found.range.line)",
            filePath: found.file, offset: found.range.offset, line: found.range.line, symbolKind: found.isFunction ? .function : .variable
        )
    }

    // MARK: - Members

    /// Of several places that set a field, those with functions count, or else the first in each file.
    private func found(in places: [LuaModuleGraph.Place<LuaFileFacts.Member>], named name: String, key: String) -> [Found] {
        let named = places.filter { $0.value.name == name }
        let functions = named.filter(\.value.isFunction)
        var files: Set<String> = []
        let chosen = functions.isEmpty ? named.filter { files.insert($0.file).inserted } : functions
        // What the field can be comes from every place that sets it.
        return chosen.map { place in
            Found(
                file: place.file, name: name, range: place.value.range,
                values: functions.isEmpty ? named.filter { $0.file == place.file }.flatMap(\.value.values) : place.value.values, types: [],
                key: key == "G" ? "G\(name)" : "\(key).\(name)", isFunction: place.value.isFunction
            )
        }
    }

    private func members(named name: String, of shapes: [Shape], depth: Int, _ search: Search) -> [Found] {
        guard depth < Self.maxDepth else { return [] }
        // The table itself comes before what it inherits from.
        let own = shapes.flatMap { ownMembers(named: name, of: $0) }
        if !own.isEmpty { return own }
        for shape in shapes {
            search.visits += 1
            guard search.visits < Self.maxVisits else { return [] }
            let inherited = members(named: name, of: parents(of: shape, depth: depth, search), depth: depth + 1, search)
            if !inherited.isEmpty { return inherited }
        }
        return []
    }

    private func ownMembers(named name: String, of shape: Shape) -> [Found] {
        switch shape {
        case .table(let key, let file):
            let places = key.hasPrefix("G") ? graph.globals[key] ?? []
                : (table.files[file]?.lua?.members[key] ?? []).map { LuaModuleGraph.Place(file: file, value: $0) }
            let found = found(in: places, named: name, key: key)
            guard found.isEmpty else { return found }
            // The annotation above a table says more about it.
            return (table.files[file]?.lua?.classes ?? []).filter { $0.table == key }.flatMap { fields(named: name, of: $0.name) }
        case .annotated(let type):
            let fields = fields(named: name, of: type)
            if !fields.isEmpty { return fields }
            return (graph.classes[type] ?? []).flatMap { place in
                place.value.table.map { ownMembers(named: name, of: .table($0, file: place.file)) } ?? []
            }
        case .function, .string, .external:
            return []
        }
    }

    private func fields(named name: String, of type: String) -> [Found] {
        (graph.classes[type] ?? []).flatMap { place in
            (table.files[place.file]?.lua?.fields[type] ?? []).filter { $0.name == name }.map { field in
                Found(file: place.file, name: name, range: field.range, values: [], types: field.types, key: nil, isFunction: false)
            }
        }
    }

    /// What a value takes its missing fields from: `__index` of its metatable, or the parents of its class.
    private func parents(of shape: Shape, depth: Int, _ search: Search) -> [Shape] {
        switch shape {
        case .table(let key, let file):
            let facts = table.files[file]?.lua
            let metatables = (facts?.metatables[key] ?? []).flatMap { shapes(of: $0, in: file, depth: depth + 1, search) }
            let index = metatables.flatMap { ownMembers(named: "__index", of: $0) }
            let classes = (facts?.classes ?? []).filter { $0.table == key }.flatMap(\.parents)
            return index.flatMap { shapes(of: $0, depth: depth + 1, search) } + classes.map(Shape.annotated)
        case .annotated(let type):
            return (graph.classes[type] ?? []).flatMap { place -> [Shape] in
                place.value.parents.map(Shape.annotated) + (place.value.table.map { [.table($0, file: place.file)] } ?? [])
            }
        case .function, .string, .external:
            return []
        }
    }

    // MARK: - Values

    private func shapes(of found: Found, depth: Int, _ search: Search) -> [Shape] {
        (found.key.map { [.table($0, file: found.file)] } ?? []) + found.types.map(Shape.annotated)
            + found.values.flatMap { shapes(of: $0, in: found.file, depth: depth, search) }
    }

    private func shapes(of expression: LuaExpression, in file: String, depth: Int, _ search: Search) -> [Shape] {
        guard depth < Self.maxDepth, search.visits < Self.maxVisits, search.seen.insert("\(file)\n\(expression.text)").inserted else { return [] }
        search.visits += 1
        defer { search.seen.remove("\(file)\n\(expression.text)") }
        var shapes: [Shape]
        switch expression.base {
        case .local(let offset):
            guard let binding = table.files[file]?.lua?.bindings[offset] else { return [] }
            shapes = [.table("L\(offset)", file: file)] + binding.types.map(Shape.annotated)
                + binding.values.flatMap { self.shapes(of: $0, in: file, depth: depth + 1, search) }
        case .global(let name):
            let found = found(in: graph.globals["G"] ?? [], named: name, key: "G")
            shapes = found.isEmpty ? [.external(name)] : found.flatMap { self.shapes(of: $0, depth: depth + 1, search) }
        case .module(let name):
            let files = graph.files(ofModule: name, from: file)
            shapes = files.isEmpty ? [.external(name)] : files.flatMap { path in
                (table.files[path]?.lua?.result ?? []).flatMap { self.shapes(of: $0, in: path, depth: depth + 1, search) }
            }
        case .table(let offset): shapes = [.table("T\(offset)", file: file)]
        case .function(let offset): shapes = [.function(offset, file: file)]
        case .string: shapes = [.string]
        }
        for step in expression.steps {
            switch step {
            case .member(let name):
                let found = members(named: name, of: shapes, depth: depth + 1, search)
                // A table inside another can get fields under its full name: `function Shop.orders.add() end`.
                let nested = shapes.compactMap { inner(name, of: $0) }
                let outside = shapes.compactMap { shape -> Shape? in
                    if case .external(let path) = shape { .external("\(path).\(name)") } else { nil }
                }
                shapes = found.isEmpty && nested.isEmpty ? outside : nested + found.flatMap { self.shapes(of: $0, depth: depth + 1, search) }
            case .call:
                shapes = shapes.flatMap { result(of: $0, depth: depth + 1, search) }
            }
        }
        return shapes.unique
    }

    private func inner(_ name: String, of shape: Shape) -> Shape? {
        guard case .table(let key, let file) = shape else { return nil }
        let inner = "\(key).\(name)"
        let exists = key.hasPrefix("G") ? graph.globals[inner] != nil : table.files[file]?.lua?.members[inner] != nil
        return exists ? .table(inner, file: file) : nil
    }

    /// What calling a value gives.
    private func result(of shape: Shape, depth: Int, _ search: Search) -> [Shape] {
        switch shape {
        case .function(let offset, let file):
            let facts = table.files[file]?.lua
            let types = facts?.returnTypes[offset] ?? []
            if !types.isEmpty { return types.map(Shape.annotated) }
            return (facts?.returns[offset] ?? []).flatMap { shapes(of: $0, in: file, depth: depth + 1, search) }
        case .external(let name):
            return [.external(results.type(returnedBy: name, in: .lua) ?? "\(name)()")]
        case .table:
            // `Order(1)` calls `__call` of the metatable.
            return members(named: "__call", of: parentsForCalls(of: shape, depth: depth, search), depth: depth, search)
                .flatMap { shapes(of: $0, depth: depth + 1, search) }.flatMap { inner -> [Shape] in
                    if case .function = inner { result(of: inner, depth: depth + 1, search) } else { [] }
                }
        case .annotated, .string:
            return []
        }
    }

    private func parentsForCalls(of shape: Shape, depth: Int, _ search: Search) -> [Shape] {
        guard case .table(let key, let file) = shape else { return [] }
        return (table.files[file]?.lua?.metatables[key] ?? []).flatMap { shapes(of: $0, in: file, depth: depth + 1, search) }
    }

    // MARK: - Hierarchies

    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        guard case .resolved(let target) = resolve(call, in: file).outcome, let declaration = table.declaration(for: target),
              declaration.kind == .function || declaration.kind == .method else { return nil }
        return declaration
    }

    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        if declaration.kind == .class { return declaration.conformances.flatMap(classes) }
        guard declaration.kind == .module, declaration.enclosingSymbol == nil else { return [] }
        let isLocal = table.files[declaration.filePath]?.lua?.bindings[declaration.range.offset] != nil
        let expression = LuaExpression(isLocal ? .local(declaration.range.offset) : .global(declaration.name))
        let search = Search()
        return shapes(of: expression, in: declaration.filePath, depth: 0, search).flatMap { parents(of: $0, depth: 0, search) }
            .compactMap(self.declaration).filter { $0.id != declaration.id }.unique
    }

    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        if declaration.kind == .class {
            return table.subtypes[declaration.name].filter { $0.language == .lua && $0.id != declaration.id }
        }
        guard declaration.kind == .module else { return [] }
        // Every table of the workspace with a metatable is asked what it takes its fields from.
        return table.files(in: .lua).filter { $0.lua?.metatables.isEmpty == false }.sorted { $0.filePath < $1.filePath }.flatMap(\.declarations)
            .filter { $0.kind == .module && supertypes(of: $0).contains { $0.id == declaration.id } }
    }

    private func classes(named name: String) -> [SymbolDeclaration] {
        table.declarations[name].filter { $0.language == .lua && $0.kind == .class }
    }

    /// The variable of a file that a table is known by.
    private func declaration(of shape: Shape) -> SymbolDeclaration? {
        guard case .table(let key, let file) = shape, !key.contains(".") else { return nil }
        if key.hasPrefix("G") { return table.declarations[String(key.dropFirst())].first { $0.language == .lua && $0.enclosingSymbol == nil } }
        guard key.hasPrefix("L"), let offset = Int(key.dropFirst()) else { return nil }
        return table.files[file]?.declarations.first { $0.range.offset == offset }
    }
}

extension LuaResolver: FrameworkResolver {
    var language: LanguageID { .lua }

    func callSites(in file: FileIndexSnapshot) -> [CallSite] { file.lua?.callSites ?? [] }
    func stringConstants(in file: FileIndexSnapshot) -> [StringConstant] { [] }

    func declarations(
        named name: String, kinds: [SymbolKind], at call: CallSite, in file: FileIndexSnapshot
    ) -> [SymbolDeclaration] {
        table.declarations[name].filter { $0.language == .lua && kinds.contains($0.kind) }
    }
}
