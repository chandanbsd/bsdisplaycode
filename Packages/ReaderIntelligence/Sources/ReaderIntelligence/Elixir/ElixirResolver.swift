import Foundation

/// Follows Elixir names through variables, modules, aliases, imports and what `use` brings into a module. It reads only
/// index data: no macro is expanded.
///
/// Elixir does not write down the types of its values, so the fields of a value that the code does not call a struct are
/// candidates and never a destination.
struct ElixirResolver: SymbolResolver {
    let table: SymbolTable
    let graph: ElixirModuleGraph
    /// What modules of frameworks import into those that `use` them.
    let results: FrameworkResults
    /// The folders of the workspace's Mix projects.
    let projects: [String]

    func covers(_ language: LanguageID) -> Bool { language == .elixir || language == .elixirTemplate }

    /// A place in the source, from where names are looked up. A template sees what the end of its module sees.
    struct Site {
        let file: FileIndexSnapshot
        let offset: Int
        /// The file and place whose directives count.
        let home: FileIndexSnapshot
        let homeOffset: Int
        let module: String?
    }

    func site(at offset: Int, in file: FileIndexSnapshot) -> Site {
        if let home = graph.templateHomes[file.filePath], let owner = table.files[home.file] {
            return Site(file: file, offset: offset, home: owner, homeOffset: home.offset, module: home.module)
        }
        let module = file.elixir?.modules.filter { $0.start <= offset && offset <= $0.end }.min { $0.end - $0.start < $1.end - $1.start }
        return Site(file: file, offset: offset, home: file, homeOffset: offset, module: module?.name)
    }

    // MARK: - Resolving

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution {
        let site = site(at: reference.range.offset, in: file)
        let arity = file.elixir?.callArities[reference.range.offset]
        guard let qualifier = reference.qualifier else {
            return resolveLocal(reference, arity: arity, at: site)
        }
        if qualifier == ElixirIndexer.attributeQualifier { return resolveAttribute(reference, at: site) }
        if qualifier == ElixirIndexer.assignQualifier { return resolveAssign(reference, at: site) }
        if qualifier.hasPrefix(ElixirIndexer.typePrefix) {
            return resolveType(reference.name, of: String(qualifier.dropFirst(ElixirIndexer.typePrefix.count)), at: site)
        }
        if qualifier.hasPrefix(ElixirIndexer.structPrefix) {
            return resolveField(reference.name, of: String(qualifier.dropFirst(ElixirIndexer.structPrefix.count)), at: site)
        }
        switch reference.kind {
        case .importModule, .typeReference: return resolveModule(qualifier, at: site)
        case .memberAccess: return resolveMember(reference, of: qualifier, at: site)
        default:
            guard qualifier != ElixirIndexer.unknownReceiver else {
                return .unresolved("The module that has '\(reference.name)' is a value here, so it is known only when the code runs.")
            }
            return resolveCall(reference.name, arity: arity, in: qualifier, at: site)
        }
    }

    /// Several modules with one name are in different projects or tests, so the one in the same file or project counts.
    private func nearest(_ declarations: [SymbolDeclaration], to site: Site) -> [SymbolDeclaration] {
        guard declarations.count > 1 else { return declarations }
        let here = declarations.filter { $0.filePath == site.home.filePath }
        if !here.isEmpty { return here }
        let project = project(of: site.home.filePath)
        let near = declarations.filter { self.project(of: $0.filePath) == project }
        return near.isEmpty ? declarations : near
    }

    private func project(of path: String) -> String? {
        WorkspacePath.ancestors(of: path).first(where: projects.contains)
    }

    private func resolution(of found: [SymbolDeclaration], named name: String, at site: Site) -> ReferenceResolution {
        ReferenceResolution(nearest(found, to: site), ambiguity: "Several declarations of '\(name)' match.")
    }

    private func external(_ names: [String], _ name: String) -> ReferenceResolution {
        let modules = names.map { ElixirSymbolName($0).module }.joined(separator: "' or '")
        return ReferenceResolution(
            outcome: .unresolved(reason: "'\(name)' comes from '\(modules)', which is not part of this workspace."),
            external: ExternalSymbolReference(language: .elixir, dotted: names.joined(separator: "|"))
        )
    }

    // MARK: - Modules

    /// The modules with a full name that code in a file can use. Those of tests are there for tests only.
    func modules(named name: String, from path: String) -> [SymbolDeclaration] {
        table.declarations[ElixirNames.lastPart(of: name)].filter {
            $0.qualifiedName == name && $0.language == .elixir && ($0.kind == .module || $0.kind == .protocol || $0.kind == .extension)
                && (!Self.isTest($0.filePath) || Self.isTest(path))
        }
    }

    private static func isTest(_ path: String) -> Bool { path.hasPrefix("test/") || path.contains("/test/") || path.hasSuffix("_test.exs") }

    /// The full names that a module's name can stand for: with an alias that `use` brings, or as it is.
    func fullNames(of name: String, at site: Site) -> [String] {
        if !modules(named: name, from: site.home.filePath).isEmpty { return [name] }
        let first = String(name.prefix { $0 != "." })
        let aliased = directives(at: site).last { $0.kind == .alias && $0.name == first && $0.module != first }
            .map { $0.module + name.dropFirst(first.count) }
        if let aliased { return [aliased, name] }
        // In a router, `scope "/", MyAppWeb do` makes `PageController` mean `MyAppWeb.PageController`.
        let scoped = (results.prefix(at: site.offset, in: site.file, resolver: self).module + [name]).joined(separator: ".")
        return scoped != name && !modules(named: scoped, from: site.home.filePath).isEmpty ? [scoped, name] : [name]
    }

    private func resolveModule(_ name: String, at site: Site) -> ReferenceResolution {
        for full in fullNames(of: name, at: site) {
            let found = modules(named: full, from: site.home.filePath)
            if !found.isEmpty { return resolution(of: found, named: full, at: site) }
            if full != name { return external([full], full) }
        }
        return external([name], name)
    }

    // MARK: - Directives

    /// The aliases and imports that apply at a place, with those that `use` brings, in the order they are written.
    func directives(at site: Site) -> [ElixirFileFacts.Directive] {
        visibleDirectives(at: site).flatMap { $0.kind == .use ? graph.expansion(of: $0).directives : [$0] }
    }

    private func visibleDirectives(at site: Site) -> [ElixirFileFacts.Directive] {
        (site.home.elixir?.directives ?? []).filter { $0.visibleFrom <= site.homeOffset && site.homeOffset < $0.visibleTo }
    }

    /// The modules that the one at `site` uses, also through others.
    private func usedModules(at site: Site) -> [String] {
        visibleDirectives(at: site).filter { $0.kind == .use }.flatMap { graph.expansion(of: $0).modules }
    }

    // MARK: - Functions

    /// The functions of a module with a name, and with a number of arguments when one is given.
    func functions(named name: String, arity: Int?, in module: String, from path: String) -> [SymbolDeclaration] {
        let files = Set(modules(named: module, from: path).map(\.filePath))
        let found = files.sorted().flatMap { table.declarations.entries(named: name, in: $0) }.filter { declaration in
            declaration.enclosingSymbol == module && [.function, .macro, .method].contains(declaration.kind) && takes(declaration, arity)
        }
        // A behaviour can declare a callback and offer a function of the same name.
        let functions = found.filter { $0.kind != .method }
        return functions.isEmpty ? found : functions
    }

    private func takes(_ declaration: SymbolDeclaration, _ arity: Int?) -> Bool {
        guard let arity else { return true }
        guard let range = table.files[declaration.filePath]?.elixir?.arities[declaration.range.offset], range.count == 2 else { return false }
        return range[0] <= arity && arity <= range[1]
    }

    private static func isOwn(_ declaration: SymbolDeclaration) -> Bool { !declaration.modifiers.contains(ElixirIndexer.quotedModifier) }
    private static func isPublic(_ declaration: SymbolDeclaration) -> Bool { !declaration.modifiers.contains(ElixirIndexer.privateModifier) }

    /// `Orders.total(order)`
    private func resolveCall(_ name: String, arity: Int?, in module: String, at site: Site) -> ReferenceResolution {
        guard let full = fullNames(of: module, at: site).first, !modules(named: full, from: site.home.filePath).isEmpty else {
            return external(["\(fullNames(of: module, at: site).first ?? module).\(name)\(arity.map { "/\($0)" } ?? "")"], name)
        }
        let isInside = site.module == full
        let named = functions(named: name, arity: nil, in: full, from: site.home.filePath).filter { Self.isOwn($0) && (isInside || Self.isPublic($0)) }
        let exact = named.filter { takes($0, arity) }
        if !exact.isEmpty { return resolution(of: exact, named: name, at: site) }

        // `use Ecto.Repo` puts functions into the module that no source in the workspace has.
        let used = modules(named: full, from: site.home.filePath).first.flatMap { table.files[$0.filePath] }.flatMap { bodySite(of: full, in: $0) }
            .map(usedModules) ?? []
        for module in used {
            let quoted = functions(named: name, arity: arity, in: module, from: site.home.filePath).filter { !Self.isOwn($0) }
            if !quoted.isEmpty { return resolution(of: quoted, named: name, at: site) }
        }
        if !named.isEmpty {
            return ReferenceResolution(outcome: .ambiguous(
                named.map { NavigationTarget(declaration: $0) },
                reason: "'\(full)' declares '\(name)' with another number of arguments than this call has."
            ))
        }
        let outside = used.filter { modules(named: $0, from: site.home.filePath).isEmpty }
        if !outside.isEmpty { return external(outside.map { "\($0).\(name)\(arity.map { "/\($0)" } ?? "")" }, name) }
        return .unresolved("'\(full)' declares no '\(name)' that this reader can see. A macro may make it.")
    }

    /// The end of a module's body, where all its directives apply.
    private func bodySite(of module: String, in file: FileIndexSnapshot) -> Site? {
        guard let body = file.elixir?.modules.last(where: { $0.name == module }) else { return nil }
        let offset = max(body.start, body.end - 1)
        return Site(file: file, offset: offset, home: file, homeOffset: offset, module: module)
    }

    /// A name with nothing before it, in Elixir's order: variables, the module's own functions, imports and `Kernel`.
    private func resolveLocal(_ reference: SymbolReference, arity: Int?, at site: Site) -> ReferenceResolution {
        let name = reference.name
        if reference.kind == .identifier, let binding = binding(named: name, at: site) {
            return ReferenceResolution(outcome: .resolved(NavigationTarget(
                id: "local:\(site.file.filePath):\(binding.range.offset)", title: name,
                subtitle: "variable · \(site.file.filePath):\(binding.range.line)", filePath: site.file.filePath, offset: binding.range.offset,
                line: binding.range.line, symbolKind: .variable
            )))
        }
        let arity = arity ?? 0
        let own = site.module.map { functions(named: name, arity: nil, in: $0, from: site.home.filePath) } ?? []
        // Code in a quote sees the functions of the module that it is written in as well.
        let exact = own.filter { takes($0, arity) }
        if !exact.isEmpty { return resolution(of: exact, named: name, at: site) }

        let imports = directives(at: site).filter { directive in
            directive.kind == .import && directive.only.map { $0.contains(name) } ?? true && directive.except?.contains(name) != true
        }
        let imported = imports.flatMap { functions(named: name, arity: arity, in: $0.module, from: site.home.filePath) }.filter { Self.isPublic($0) && Self.isOwn($0) }
        if !imported.isEmpty { return resolution(of: imported.unique, named: name, at: site) }

        let used = usedModules(at: site)
        let quoted = used.flatMap { functions(named: name, arity: arity, in: $0, from: site.home.filePath) }.filter { !Self.isOwn($0) }
        if !quoted.isEmpty { return resolution(of: quoted.unique, named: name, at: site) }

        if ElixirNames.specialForms.contains(name) { return external(["Kernel.SpecialForms.\(name)/\(arity)"], name) }
        if ElixirNames.kernel.contains(name) { return external(["Kernel.\(name)/\(arity)"], name) }
        let outside = externalImports(of: name, imports: imports, used: used, at: site)
        // A call that no function of the module takes has to be to an imported one.
        if !own.isEmpty, reference.kind == .call, outside.isEmpty {
            return ReferenceResolution(outcome: .ambiguous(
                own.map { NavigationTarget(declaration: $0) }, reason: "'\(name)' is declared here with another number of arguments than this call has."
            ))
        }
        // A plain word that nothing declares is more likely a variable that a macro made.
        guard !outside.isEmpty, reference.kind == .call || imports.contains(where: { $0.only != nil }) else {
            return .unresolved("Nothing that this module declares or imports is called '\(name)'. A macro may make it.")
        }
        return external(outside.map { "\($0).\(name)/\(arity)" }, name)
    }

    /// The modules outside the workspace that can have an imported name. One that names what it imports says for sure.
    private func externalImports(
        of name: String, imports: [ElixirFileFacts.Directive], used: [String], at site: Site
    ) -> [String] {
        // What `Kernel` has is known, so an `import Kernel, except: […]` adds nothing.
        let outside = imports.filter { $0.module != "Kernel" && modules(named: $0.module, from: site.home.filePath).isEmpty }
        if let certain = outside.last(where: { $0.only != nil }) { return [certain.module] }
        let brought = used.filter { modules(named: $0, from: site.home.filePath).isEmpty }.flatMap { results.imports(byUsing: $0, in: .elixir) ?? [$0] }
        // An imported module of the workspace can have its functions from one that it uses, as a factory from ExMachina.
        let passedOn = imports.filter { $0.only == nil }.flatMap { directive in
            modules(named: directive.module, from: site.home.filePath).compactMap { table.files[$0.filePath] }.prefix(1)
                .compactMap { bodySite(of: directive.module, in: $0) }.flatMap(usedModules)
        }.filter { modules(named: $0, from: site.home.filePath).isEmpty }
        return (outside.reversed().map(\.module) + brought + passedOn).unique
    }

    // MARK: - Values

    private func binding(named name: String, at site: Site) -> ElixirFileFacts.Binding? {
        (site.file.elixir?.bindings ?? []).filter { $0.name == name && $0.isVisible(at: site.offset) }.max { $0.range.offset < $1.range.offset }
    }

    /// A module attribute is what it was last set to before this place.
    private func resolveAttribute(_ reference: SymbolReference, at site: Site) -> ReferenceResolution {
        let found = table.declarations.entries(named: reference.name, in: site.file.filePath).filter { $0.enclosingSymbol == site.module }
        guard let declaration = found.last(where: { $0.range.offset < site.offset }) ?? found.first else {
            return .unresolved("This module does not set '\(reference.name)'. A macro or the compiler may.")
        }
        return ReferenceResolution([declaration], ambiguity: "")
    }

    /// `@orders` in a template is declared by the component's `attr`, or given by a function of the module.
    private func resolveAssign(_ reference: SymbolReference, at site: Site) -> ReferenceResolution {
        let assigns = (site.home.elixir?.assigns ?? []).filter { $0.name == reference.name }
        let functions = site.home.declarations.filter { $0.kind == .function && $0.enclosingSymbol == site.module }.map(\.range.offset)
        let start = functions.last { $0 < site.homeOffset } ?? 0
        let previous = functions.last { $0 < start } ?? 0
        let declared = assigns.filter { $0.isDeclared && $0.range.offset > previous && $0.range.offset < start }
        let given = declared.isEmpty ? assigns.filter { !$0.isDeclared && $0.template == nil } : declared
        let found = given.isEmpty ? rendered(reference.name, at: site) : given.map { (site.home.filePath, $0) }
        func targets(_ found: [(file: String, assign: ElixirFileFacts.Assign)]) -> [NavigationTarget] {
            found.map { path, assign in
                NavigationTarget(
                    id: "assign:\(path):\(assign.range.offset)", title: assign.name, subtitle: "\(path):\(assign.range.line)", filePath: path,
                    offset: assign.range.offset, line: assign.range.line, symbolKind: .variable
                )
            }
        }
        if found.count == 1 { return ReferenceResolution(outcome: .resolved(targets(found)[0])) }
        if !found.isEmpty {
            return ReferenceResolution(outcome: .ambiguous(targets(found), reason: "Several places give the template '\(reference.name)'."))
        }
        if ElixirNames.phoenixAssigns.contains(reference.name) {
            return .unresolved("Phoenix itself gives templates the value '\(reference.name)'.")
        }
        // A plug or a hook of any module can assign it.
        let elsewhere = table.files(in: .elixir).sorted { $0.filePath < $1.filePath }.flatMap { file in
            (file.elixir?.assigns ?? []).filter { $0.name == reference.name && !$0.isDeclared && $0.template == nil }.map { (file.filePath, $0) }
        }
        return elsewhere.isEmpty
            ? .unresolved("Nothing in the workspace gives a template a value called '\(reference.name)'.")
            : ReferenceResolution(outcome: .ambiguous(
                targets(elsewhere), reason: "The template's own module does not assign '\(reference.name)'. These places assign one."
            ))
    }

    /// Where a controller gives a value to a template: `render(conn, :show, order: order)` in `OrderController` for
    /// `show.html.heex` of `OrderHTML`.
    private func rendered(_ name: String, at site: Site) -> [(file: String, assign: ElixirFileFacts.Assign)] {
        guard site.file.language == .elixirTemplate, let module = site.module else { return [] }
        let template = (site.file.filePath as NSString).lastPathComponent.prefix { $0 != "." }
        var base = ElixirNames.lastPart(of: module)
        for suffix in ["HTML", "View"] where base.hasSuffix(suffix) { base = String(base.dropLast(suffix.count)) }
        let owners = (table.declarations["\(base)Controller"] + table.declarations[base]).filter { $0.language == .elixir && $0.kind == .module }
        var found: [(file: String, assign: ElixirFileFacts.Assign)] = []
        for path in owners.map(\.filePath).unique {
            let assigns = table.files[path]?.elixir?.assigns ?? []
            found += assigns.filter { $0.name == name && $0.template == String(template) }.map { (path, $0) }
        }
        return found
    }

    private func fields(named name: String, in module: String) -> [SymbolDeclaration] {
        table.declarations[name].filter { $0.kind == .property && $0.language == .elixir && $0.enclosingSymbol == module }
    }

    /// `total` in `%Order{total: 1}`
    private func resolveField(_ name: String, of module: String, at site: Site) -> ReferenceResolution {
        guard let full = fullNames(of: module, at: site).first, !modules(named: full, from: site.home.filePath).isEmpty else {
            return external([fullNames(of: module, at: site).first ?? module], name)
        }
        let found = fields(named: name, in: full)
        return found.isEmpty ? .unresolved("The struct '\(full)' declares no field '\(name)' that this reader can see.")
            : resolution(of: found, named: name, at: site)
    }

    private func resolveMember(_ reference: SymbolReference, of receiver: String, at site: Site) -> ReferenceResolution {
        if let type = binding(named: receiver, at: site)?.type { return resolveField(reference.name, of: type, at: site) }
        let found = table.declarations[reference.name].filter { $0.kind == .property && $0.language == .elixir }
        guard !found.isEmpty else {
            return .unresolved("The type of the value before '.\(reference.name)' is not written in the code.")
        }
        return ReferenceResolution(outcome: .ambiguous(
            found.sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) },
            reason: "The type of the value before '.\(reference.name)' is not known here. These structs have such a field."
        ))
    }

    private func resolveType(_ name: String, of module: String, at site: Site) -> ReferenceResolution {
        guard let full = module.isEmpty ? site.module : fullNames(of: module, at: site).first else {
            return .unresolved("No type '\(name)' was found.")
        }
        let found = table.declarations[name].filter { $0.kind == .typeAlias && $0.language == .elixir && $0.enclosingSymbol == full }
        if !found.isEmpty { return resolution(of: found, named: name, at: site) }
        return modules(named: full, from: site.home.filePath).isEmpty ? external(["t:\(full).\(name)"], name)
            : .unresolved("'\(full)' declares no type '\(name)' that this reader can see. A macro may make it.")
    }

    // MARK: - Hierarchies

    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        guard case .resolved(let target) = resolve(call, in: file).outcome, let declaration = table.declaration(for: target),
              [.function, .macro, .method].contains(declaration.kind) else { return nil }
        return declaration
    }

    /// The behaviours of a module that declare callbacks, and the protocol that an implementation is for.
    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard let file = table.files[declaration.filePath], [.module, .extension].contains(declaration.kind) else { return [] }
        let site = site(at: declaration.range.offset, in: file)
        return declaration.conformances.flatMap { nearest(modules(named: $0, from: site.home.filePath), to: site) }.filter { $0.kind == .protocol || hasCallbacks($0) }
    }

    /// The implementations of a protocol, or the modules that state a behaviour.
    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard declaration.kind == .protocol || hasCallbacks(declaration) else { return [] }
        return table.subtypes[declaration.name].filter {
            $0.language == .elixir && $0.id != declaration.id && $0.conformances.contains(declaration.qualifiedName)
        }
    }

    private func hasCallbacks(_ declaration: SymbolDeclaration) -> Bool {
        table.files[declaration.filePath]?.declarations.contains {
            $0.kind == .method && $0.enclosingSymbol == declaration.qualifiedName
        } == true
    }
}

/// A name outside the workspace: `Enum.map/2`, `:ets.new/2`, the module `Ecto.Query` or the type `t:String.t`.
struct ElixirSymbolName: Hashable, Sendable {
    let module: String
    let member: String?
    let arity: Int?
    let isType: Bool

    init(_ text: String) {
        isType = text.hasPrefix("t:")
        let name = isType ? text.dropFirst(2) : text[...]
        let slash = name.lastIndex(of: "/")
        arity = slash.flatMap { Int(name[name.index(after: $0)...]) }
        let path = arity == nil ? name : name[..<(slash ?? name.endIndex)]
        // A module's parts start with a capital, and what it offers with a small letter.
        let dot = path.dropFirst().lastIndex(of: ".")
        let last = dot.map { path[path.index(after: $0)...] }
        if let dot, let last, last.first?.isUppercase != true {
            module = String(path[..<dot])
            member = String(last)
        } else {
            module = String(path)
            member = nil
        }
    }
}
