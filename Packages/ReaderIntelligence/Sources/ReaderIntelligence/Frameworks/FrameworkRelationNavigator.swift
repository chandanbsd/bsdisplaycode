import Foundation

/// Follows data-only framework relations from a literal in a call to the declaration or file it names.
///
/// A relation applies only when the call resolves to the callee the rule names, so a project's own function
/// with the same last name is never mistaken for the framework's.
struct FrameworkRelationNavigator {
    let resolver: any FrameworkResolver
    /// The rules about the resolver's language.
    let rules: [FrameworkRelationRule]
    let workspaceFiles: [String]

    init(resolver: any FrameworkResolver, rules: [FrameworkRelationRule], workspaceFiles: [String]) {
        self.resolver = resolver
        self.rules = rules.filter { $0.language == resolver.language }
        self.workspaceFiles = workspaceFiles
    }

    private var table: SymbolTable { resolver.table }

    private struct RouteSite {
        let call: CallSite
        let file: FileIndexSnapshot
        let rule: FrameworkRelationRule
        /// The route's path, such as `/orders/<id>`.
        let path: CallArgument
    }

    /// What one rule found, or why it found nothing.
    private struct Match {
        var targets: [NavigationTarget] = []
        var reason: String?

        static func nothing(_ reason: String) -> Match { Match(reason: reason) }

        static func declarations(_ declarations: [SymbolDeclaration]) -> Match {
            Match(targets: declarations.sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) })
        }
    }

    private static let httpMethods: Set<String> = [
        "delete", "get", "head", "options", "patch", "post", "put", "trace",
    ]

    // MARK: - Following a literal

    /// Where the string literal at `offset` leads, or `nil` when no rule applies to it, so ordinary navigation
    /// can go on.
    func destination(at offset: Int, in path: String) -> NavigationOutcome? {
        guard !rules.isEmpty, let file = table.files[path] else { return nil }
        let callees = Set(rules.flatMap(\.callees))
        for call in resolver.callSites(in: file) {
            guard let argument = call.arguments.first(where: {
                $0.kind != .name && $0.range.contains(utf16Offset: offset)
            }), let callee = resolver.callee(of: call, in: file, among: callees) else { continue }
            let about = rules.filter { $0.callees.contains(callee) }
            let matching = about.filter { $0.argument.matches(argument, of: call) }
            // `:home` in `get "/", PageController, :home` names the view's function, as `only: [:index]` does.
            let members = about.filter { rule in
                rule.handlerMember?.matches(argument, of: call) == true || (!rule.actions.isEmpty && argument.label == "only")
            }
            guard !matching.isEmpty || !members.isEmpty else { continue }
            let matches = matching.map { match($0, argument: argument, call: call, file: file) }
                + members.map { view(of: call, rule: $0, file: file, member: argument.value) }
            return outcome(of: matches, value: argument.value)
        }
        return nil
    }

    private func outcome(of matches: [Match], value: String) -> NavigationOutcome {
        var seen: Set<String> = []
        let targets = matches.flatMap(\.targets).filter { seen.insert($0.id).inserted }
        switch targets.count {
        case 0:
            return .unresolved(reason: matches.lazy.compactMap(\.reason).first ?? "Nothing in the workspace matches '\(value)'.")
        case 1:
            return .resolved(targets[0])
        default:
            return .ambiguous(
                targets.sorted { ($0.filePath, $0.offset) < ($1.filePath, $1.offset) },
                reason: "Several declarations match '\(value)'."
            )
        }
    }

    private func match(
        _ rule: FrameworkRelationRule, argument: CallArgument, call: CallSite, file: FileIndexSnapshot
    ) -> Match {
        switch rule.kind {
        case .resource: resource(named: argument.value, rule: rule, call: call)
        case .symbol: symbol(named: argument.value, rule: rule, call: call, file: file)
        case .module: module(named: argument.value, from: file.filePath)
        case .table: tableOrColumn(named: argument.value, rule: rule)
        case .endpoint: endpoint(named: argument.value, rule: rule)
        case .route: view(of: call, rule: rule, file: file)
        case .field: field(named: argument.value, call: call, file: file)
        case .label: label(argument.value, rule: rule, file: file)
        }
    }

    // MARK: - Kinds of relation

    private func resource(named value: String, rule: FrameworkRelationRule, call: CallSite) -> Match {
        do {
            let module = moduleName(around: call, without: rule.moduleSuffix)
            let patterns = try rule.targetPatterns.map {
                try WorkspacePathPattern(
                    $0.replacingOccurrences(of: "{module}", with: module), value: value, transforms: rule.transforms
                )
            }
            let paths = patterns.flatMap { $0.matches(in: workspaceFiles) }
            guard !paths.isEmpty else {
                // It can exist in a format that the app does not show.
                let missing = "The app shows no file for '\(value)' in this workspace."
                let places = Set(patterns.map(\.path)).subtracting([value]).sorted().map { "'\($0)'" }
                return .nothing(places.isEmpty ? missing : "\(missing) It would be \(places.joined(separator: " or ")).")
            }
            return Match(targets: paths.map {
                NavigationTarget(resource: $0, ruleID: rule.id, description: rule.description, destinationKind: rule.destinationKind)
            })
        } catch let error as WorkspacePathPattern.UnsafeValue {
            return .nothing(error.reason)
        } catch {
            return .nothing(error.localizedDescription)
        }
    }

    /// `order_item` for a call in `MyAppWeb.OrderItemController.show/2`.
    private func moduleName(around call: CallSite, without suffix: String?) -> String {
        let parts = call.scope.split(separator: ".").filter { $0.first?.isUppercase == true }
        var name = parts.last.map(String.init) ?? ""
        if let suffix, name.hasSuffix(suffix), name != suffix { name = String(name.dropLast(suffix.count)) }
        return ValueTransform.snakeCase.apply(to: name)
    }

    /// The calls that have the same literal at the other end. Those in the same file are meant, if there are any.
    private func label(_ value: String, rule: FrameworkRelationRule, file: FileIndexSnapshot) -> Match {
        let callees = Set(rule.labelCallees)
        func targets(in files: [FileIndexSnapshot]) -> [NavigationTarget] {
            files.flatMap { file in
                resolver.callSites(in: file).compactMap { call -> NavigationTarget? in
                    guard let label = call.arguments.first(where: { $0.kind == .string && $0.label == nil }), label.value == value,
                          resolver.callee(of: call, in: file, among: callees) != nil else { return nil }
                    return NavigationTarget(
                        id: "fw:\(rule.id):\(file.filePath):\(label.range.offset)", title: value,
                        subtitle: "\(rule.description) · \(file.filePath):\(label.range.line)", filePath: file.filePath,
                        offset: label.range.offset, line: label.range.line, symbolKind: .other
                    )
                }
            }
        }
        let near = targets(in: resolver.labelFiles(for: file))
        let found = near.isEmpty ? targets(in: table.files(in: resolver.language)) : near
        return found.isEmpty ? .nothing("Nothing in the workspace is declared for '\(value)'.") : Match(targets: found)
    }

    private func symbol(named value: String, rule: FrameworkRelationRule, call: CallSite, file: FileIndexSnapshot) -> Match {
        let found = resolver.declarations(named: value, kinds: rule.symbolKinds, at: call, in: file)
        return found.isEmpty ? .nothing("Nothing named '\(value)' was found in the workspace.") : .declarations(found)
    }

    private func module(named value: String, from path: String) -> Match {
        let targets = resolver.modules(named: value, from: path)
        return targets.isEmpty ? .nothing("No module '\(value)' was found in the workspace.") : Match(targets: targets)
    }

    private func field(named value: String, call: CallSite, file: FileIndexSnapshot) -> Match {
        let fields = resolver.fields(named: value.split(separator: ".").map(String.init), at: call, in: file)
        return fields.isEmpty ? .nothing("No field named '\(value)' was found in the workspace.") : .declarations(fields)
    }

    /// `orders` names a table, and `orders.id` a column of it.
    private func tableOrColumn(named value: String, rule: FrameworkRelationRule) -> Match {
        let parts = value.split(separator: ".").map(String.init)
        guard let last = parts.last else { return .nothing("'\(value)' does not name a table.") }
        let column = parts.count > 1 ? last : nil
        let name = parts.count > 1 ? parts[parts.count - 2] : last
        let owners = table.files(in: resolver.language).flatMap { types(in: $0, withTable: name, rule: rule) }
        guard !owners.isEmpty else {
            return .nothing("No type in the workspace names '\(name)' as its table with `\(rule.tableNameMember)`.")
        }
        guard let column else { return .declarations(owners) }
        let columns = owners.flatMap { owner in
            (table.files[owner.filePath]?.declarations ?? [])
                .filter { $0.name == column && $0.enclosingSymbol == owner.qualifiedName }
        }
        guard !columns.isEmpty else {
            return .nothing("Table '\(name)' is declared, but its class has no column named '\(column)'.")
        }
        return .declarations(columns)
    }

    /// The types that name `name` as their table, and those the framework gives it to because they name none.
    private func types(
        in file: FileIndexSnapshot, withTable name: String, rule: FrameworkRelationRule
    ) -> [SymbolDeclaration] {
        let constants = resolver.stringConstants(in: file).filter { $0.name == rule.tableNameMember }
        let stated = constants.filter { $0.value == name }.compactMap { constant in
            file.declarations.first { $0.qualifiedName == constant.scope }
        }
        guard rule.transforms != [.identity] else { return stated }
        let namedElsewhere = Set(constants.map(\.scope))
        return stated + file.declarations.filter { declaration in
            declaration.kind == .struct && !namedElsewhere.contains(declaration.qualifiedName)
                && rule.transforms.reduce(declaration.name) { $1.apply(to: $0) } == name
        }
    }

    /// `bp.detail`, `shop:detail` and `detail` all name the endpoint `detail`: the label a route gives itself, or
    /// the function a route decorates.
    private func endpoint(named value: String, rule: FrameworkRelationRule) -> Match {
        guard let name = value.split(whereSeparator: { $0 == ":" || $0 == "." }).last.map(String.init) else {
            return .nothing("'\(value)' does not name an endpoint.")
        }
        let targets = routeSites().compactMap { route -> NavigationTarget? in
            guard let labelKeyword = rule.routeLabel else {
                return decorated(by: route.call, in: route.file).flatMap {
                    $0.name == name ? NavigationTarget(declaration: $0) : nil
                }
            }
            guard let label = route.call.arguments.first(where: { $0.label == labelKeyword && $0.kind == .string }),
                  label.value == name else { return nil }
            let path = route.file.filePath
            return NavigationTarget(
                id: "fw:\(rule.id):\(path):\(label.range.offset)", title: name,
                subtitle: "\(rule.description) · \(path):\(label.range.line)", filePath: path,
                offset: label.range.offset, line: label.range.line, symbolKind: .route
            )
        }
        return targets.isEmpty
            ? .nothing("No route handler or route is named '\(name)' in the workspace.") : Match(targets: targets)
    }

    private func decorated(by call: CallSite, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        call.decorates.flatMap { name in file.declarations.first { $0.qualifiedName == name } }
    }

    /// The view a route serves: the function it decorates, or the ones it is given.
    ///
    /// - Parameter member: The function of a view that is a module, when only that one is asked for.
    private func view(
        of call: CallSite, rule: FrameworkRelationRule, file: FileIndexSnapshot, member: String? = nil
    ) -> Match {
        guard rule.handlerArgument != nil else {
            guard let view = decorated(by: call, in: file) else {
                return .nothing("This route does not decorate a function in the workspace.")
            }
            return .declarations([view])
        }
        let views = views(of: call, rule: rule, file: file)
        guard !views.isEmpty else {
            return .nothing(
                "This route's view is not a plain name. It may be an anonymous function or a nested list of routes, which is in the route's own call."
            )
        }
        let names = member.map { [$0] } ?? memberNames(of: call, rule: rule)
        let matches = views.map { view in
            let match = self.view(view, rule: rule, file: file)
            guard !names.isEmpty else { return match }
            let members = match.targets.flatMap { module in names.flatMap { resolver.members(named: $0, of: module) } }
            // A view can have its function from a macro, and then its module is as far as the code goes.
            return members.isEmpty ? match : .declarations(members)
        }
        return Match(targets: matches.flatMap(\.targets), reason: matches.lazy.compactMap(\.reason).first)
    }

    /// The functions of a module that a route call names: one, or one for each route it makes.
    private func memberNames(of call: CallSite, rule: FrameworkRelationRule) -> [String] {
        if let selector = rule.handlerMember {
            return call.arguments.filter { $0.kind == .string && selector.matches($0, of: call) }.map(\.value)
        }
        return actions(of: call, rule: rule).map(\.name)
    }

    private func actions(of call: CallSite, rule: FrameworkRelationRule) -> [FrameworkRouteAction] {
        func names(_ label: String) -> [String] { call.arguments.filter { $0.label == label && $0.kind == .string }.map(\.value) }
        let (only, except) = (names("only"), names("except"))
        return rule.actions.filter { (only.isEmpty || only.contains($0.name)) && !except.contains($0.name) }
    }

    /// The arguments that name a route's views: its own, or those of the calls chained after it.
    private func views(of call: CallSite, rule: FrameworkRelationRule, file: FileIndexSnapshot) -> [CallArgument] {
        guard let selector = rule.handlerArgument else { return [] }
        return ([call] + handlerCalls(after: call, rule: rule, file: file)).flatMap { call -> [CallArgument] in
            let names = call.arguments.filter { $0.kind == .name && selector.matches($0, of: call) }
            let wrapped = names.filter { $0.wrappers.last.map(rule.handlerWrappers.contains) ?? false }
            // `HandlerFunc(list)` is about `list`. Any other call stands for the function that makes the view.
            return wrapped.isEmpty
                ? names.filter { $0.wrappers.isEmpty && !rule.handlerWrappers.contains(SymbolTable.baseName(of: $0.value)) } : wrapped
        }
    }

    private func handlerCalls(after call: CallSite, rule: FrameworkRelationRule, file: FileIndexSnapshot) -> [CallSite] {
        guard !rule.handlerCalls.isEmpty else { return [] }
        let calls = resolver.callSites(in: file)
        var chained: [CallSite] = []
        var start = call.calleeRange.offset
        while let next = calls.first(where: { $0.chainedOn == start }) {
            start = next.calleeRange.offset
            if rule.handlerCalls.contains(SymbolTable.baseName(of: next.callee)) { chained.append(next) }
        }
        return chained
    }

    private func view(_ view: CallArgument, rule: FrameworkRelationRule, file: FileIndexSnapshot) -> Match {
        // `OrderView.as_view()` is served by `OrderView`.
        var name = view.value
        var segments = view.segments[...]
        for suffix in rule.stripSuffixes where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            segments = segments.dropLast(suffix.split(separator: ".").count)
        }
        guard let last = segments.last, let reference = resolver.reference(at: last, in: file) else {
            return .nothing("The view '\(name)' could not be read.")
        }
        switch resolver.resolve(reference, in: file).outcome {
        case .resolved(let target): return Match(targets: [target])
        case .ambiguous(let targets, _): return Match(targets: targets)
        case .unresolved(let reason): return .nothing(reason)
        }
    }

    // MARK: - Routes

    /// Every call that declares a route, by file and position.
    private func routeSites() -> [RouteSite] {
        let routeRules = rules.filter { $0.kind == .route }
        let callees = Set(routeRules.flatMap(\.callees))
        // Resolving a callee is the slow part, so calls whose last name no rule mentions are skipped first.
        let lastNames = Set(callees.map(SymbolTable.baseName))
        guard !lastNames.isEmpty else { return [] }
        return table.files(in: resolver.language).flatMap { file in
            resolver.callSites(in: file).flatMap { call -> [RouteSite] in
                guard lastNames.contains(SymbolTable.baseName(of: call.callee)),
                      let callee = resolver.callee(of: call, in: file, among: callees) else { return [] }
                return routeRules.filter { $0.callees.contains(callee) }.compactMap { rule in
                    call.arguments.first { $0.kind == .string && rule.argument.matches($0, of: call) }
                        .map { RouteSite(call: call, file: file, rule: rule, path: $0) }
                }
            }
        }
        .sorted { ($0.file.filePath, $0.call.calleeRange.offset) < ($1.file.filePath, $1.call.calleeRange.offset) }
    }

    /// One symbol for each view of each route, named by its method and path, so symbol search can find a route by
    /// its URL.
    func routes() -> [SymbolDeclaration] {
        routeSites().flatMap { route -> [SymbolDeclaration] in
            let views = views(of: route.call, rule: route.rule, file: route.file)
            let actions = actions(of: route.call, rule: route.rule)
            if !actions.isEmpty {
                return actions.map { action in
                    symbol(for: route, view: views.first.map { "\($0.value).\(action.name)" }, action: action)
                }
            }
            guard !views.isEmpty else { return [symbol(for: route, view: route.call.decorates)] }
            let member = memberNames(of: route.call, rule: route.rule).first.map { ".\($0)" } ?? ""
            return views.map { symbol(for: route, view: $0.value + member, wrappers: $0.wrappers) }
        }
    }

    private func symbol(
        for route: RouteSite, view: String?, wrappers: [String] = [], action: FrameworkRouteAction? = nil
    ) -> SymbolDeclaration {
        // Go's `"GET /orders"` states the method in the path.
        let statesMethod = route.path.value.split(separator: " ").count == 2
        let path = FrameworkResults.joining(resolver.pathPrefix(of: route.call, in: route.file), route.path.value) + (action?.path ?? "")
        let name = statesMethod ? route.path.value : "\(action?.method ?? method(of: route, wrappers: wrappers)) \(path)"
        return SymbolDeclaration(
            id: "\(route.file.filePath):\(route.path.range.offset):route:\(name)",
            name: path, qualifiedName: name, kind: .route, language: resolver.language,
            filePath: route.file.filePath, range: route.path.range, enclosingSymbol: route.call.decorates,
            signature: view.map { "\(name) → \($0)" }
        )
    }

    /// `GET|POST` from a `methods` argument, the method in another argument, or the one that a decorator such as
    /// `app.get` or a wrapper such as `get(list)` is named after. `ROUTE` when none says.
    private func method(of route: RouteSite, wrappers: [String]) -> String {
        if let methods = route.call.arguments.first(where: { $0.label == "methods" && $0.kind == .stringList }) {
            return methods.value.split(separator: ",").map { $0.uppercased() }.joined(separator: "|")
        }
        let strings = route.call.arguments.filter { $0.kind == .string && $0.label == nil }.map(\.value)
        let names = strings + wrappers.reversed() + [SymbolTable.baseName(of: route.call.callee)]
        return names.first { Self.httpMethods.contains($0.lowercased()) }?.uppercased() ?? "ROUTE"
    }
}
