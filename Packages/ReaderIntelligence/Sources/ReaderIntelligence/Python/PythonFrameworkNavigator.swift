import Foundation

/// Follows data-only framework relations from a literal in a call to the declaration or file it names.
///
/// A relation applies only when the call resolves to the callee the rule names, so a project's own function
/// with the same last name is never mistaken for the framework's.
struct PythonFrameworkNavigator {
    let resolver: PythonResolver
    let rules: [FrameworkRelationRule]
    let workspaceFiles: [String]

    private var table: SymbolTable { resolver.table }

    private struct RouteSite {
        let call: PythonCallSite
        let file: FileIndexSnapshot
        let rule: FrameworkRelationRule
        /// The route's path, such as `/orders/<id>`.
        let path: PythonCallArgument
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
        guard !rules.isEmpty, let file = table.files[path], let facts = file.python else { return nil }
        for call in facts.callSites {
            guard let argument = call.arguments.first(where: {
                $0.kind != .name && $0.range.contains(utf16Offset: offset)
            }), let callee = callee(of: call, in: file) else { continue }
            let matching = rules.filter { $0.callees.contains(callee) && $0.argument.matches(argument) }
            guard !matching.isEmpty else { continue }
            return outcome(of: matching.map { match($0, argument: argument, call: call, file: file) }, value: argument.value)
        }
        return nil
    }

    /// The dotted name a call resolves to outside the workspace, such as `flask.Flask.route`.
    private func callee(of call: PythonCallSite, in file: FileIndexSnapshot) -> String? {
        reference(at: call.calleeRange, in: file).flatMap { resolver.resolve($0, in: file).external?.dotted }
    }

    private func reference(at range: SourceRange, in file: FileIndexSnapshot) -> SymbolReference? {
        file.references.first { $0.range.offset == range.offset && $0.range.length == range.length }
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
        _ rule: FrameworkRelationRule, argument: PythonCallArgument, call: PythonCallSite, file: FileIndexSnapshot
    ) -> Match {
        switch rule.kind {
        case .resource: resource(named: argument.value, rule: rule)
        case .symbol: symbol(named: argument.value, rule: rule, from: file.filePath)
        case .module: module(named: argument.value, from: file.filePath)
        case .table: tableOrColumn(named: argument.value)
        case .endpoint: endpoint(named: argument.value, rule: rule)
        case .route: handler(of: call, rule: rule, file: file)
        }
    }

    // MARK: - Kinds of relation

    private func resource(named value: String, rule: FrameworkRelationRule) -> Match {
        do {
            let paths = try rule.targetPatterns.flatMap {
                try WorkspacePathPattern($0, value: value, transforms: rule.transforms).matches(in: workspaceFiles)
            }
            guard !paths.isEmpty else {
                return .nothing("No file for '\(value)' was found under a templates folder in the workspace.")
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

    /// `Order`, `shop.Order` and `shop.models.Order` name a declaration by its app and module.
    private func symbol(named value: String, rule: FrameworkRelationRule, from path: String) -> Match {
        let parts = value.split(separator: ".").map(String.init)
        guard let name = parts.last, name != "self" else { return .nothing("'\(value)' does not name a declaration.") }
        let namesType = rule.symbolKinds.contains(where: \.isType)
        var candidates = table.declarations[name].filter { declaration in
            declaration.language == .python && declaration.enclosingSymbol == nil
                && (declaration.kind.isType ? namesType : rule.symbolKinds.contains(declaration.kind))
        }
        let qualifiers = parts.dropLast()
        if qualifiers.isEmpty {
            let inSameFile = candidates.filter { $0.filePath == path }
            if !inSameFile.isEmpty { candidates = inSameFile }
        } else {
            candidates.removeAll { !Self.path($0.filePath, passesThrough: qualifiers) }
        }
        guard !candidates.isEmpty else { return .nothing("No class named '\(value)' was found in the workspace.") }
        return .declarations(candidates)
    }

    /// Whether every name appears among a module's folders and file name, in order.
    private static func path(_ path: String, passesThrough names: ArraySlice<String>) -> Bool {
        var remaining = names
        for component in PythonResolver.moduleStem(path).split(separator: "/") where remaining.first == String(component) {
            remaining = remaining.dropFirst()
        }
        return remaining.isEmpty
    }

    private func module(named value: String, from path: String) -> Match {
        let targets = resolver.moduleEntities(dotted: value, level: 0, from: path, absoluteFallback: false)
            .compactMap { entity -> NavigationTarget? in
                guard case .module(let path) = entity else { return nil }
                return PythonResolver.moduleTarget(path)
            }
        return targets.isEmpty ? .nothing("No module '\(value)' was found in the workspace.") : Match(targets: targets)
    }

    /// `orders` names a table, and `orders.id` a column of it.
    private func tableOrColumn(named value: String) -> Match {
        let parts = value.split(separator: ".").map(String.init)
        guard let last = parts.last else { return .nothing("'\(value)' does not name a table.") }
        let column = parts.count > 1 ? last : nil
        let name = parts.count > 1 ? parts[parts.count - 2] : last
        let classes = table.files(in: .python).flatMap { file in
            (file.python?.stringConstants ?? [])
                .filter { $0.name == "__tablename__" && $0.value == name }
                .compactMap { constant in file.declarations.first { $0.qualifiedName == constant.scope } }
        }
        guard !classes.isEmpty else {
            return .nothing("No class sets `__tablename__ = \"\(name)\"` in the workspace.")
        }
        guard let column else { return .declarations(classes) }
        let columns = classes.flatMap { owner in
            (table.files[owner.filePath]?.declarations ?? [])
                .filter { $0.name == column && $0.enclosingSymbol == owner.qualifiedName }
        }
        guard !columns.isEmpty else {
            return .nothing("Table '\(name)' is declared, but its class has no column named '\(column)'.")
        }
        return .declarations(columns)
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

    private func decorated(by call: PythonCallSite, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        call.decorates.flatMap { name in file.declarations.first { $0.qualifiedName == name } }
    }

    /// The view a route serves: the function it decorates, or the one it is given.
    private func handler(of call: PythonCallSite, rule: FrameworkRelationRule, file: FileIndexSnapshot) -> Match {
        guard let selector = rule.handlerArgument else {
            guard let view = decorated(by: call, in: file) else {
                return .nothing("This route does not decorate a function in the workspace.")
            }
            return .declarations([view])
        }
        guard let view = call.arguments.first(where: { $0.kind == .name && selector.matches($0) }) else {
            return .nothing(
                "This route's view is not a plain name, such as `include(...)` or a lambda. Follow the string inside it instead."
            )
        }
        // `OrderView.as_view()` is served by `OrderView`.
        var name = view.value
        var segments = view.segments[...]
        for suffix in rule.stripSuffixes where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
            segments = segments.dropLast(suffix.split(separator: ".").count)
        }
        guard let last = segments.last, let reference = reference(at: last, in: file) else {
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
        // Resolving a callee is the slow part, so calls whose last name no rule mentions are skipped first.
        let lastNames = Set(routeRules.flatMap(\.callees).map(SymbolTable.baseName))
        guard !lastNames.isEmpty else { return [] }
        return table.files(in: .python).flatMap { file in
            (file.python?.callSites ?? []).flatMap { call -> [RouteSite] in
                guard lastNames.contains(SymbolTable.baseName(of: call.callee)), let callee = callee(of: call, in: file)
                else { return [] }
                return routeRules.filter { $0.callees.contains(callee) }.compactMap { rule in
                    call.arguments.first { $0.kind == .string && rule.argument.matches($0) }
                        .map { RouteSite(call: call, file: file, rule: rule, path: $0) }
                }
            }
        }
        .sorted { ($0.file.filePath, $0.call.calleeRange.offset) < ($1.file.filePath, $1.call.calleeRange.offset) }
    }

    /// One symbol for each route, named by its method and path, so symbol search can find a route by its URL.
    func routes() -> [SymbolDeclaration] {
        routeSites().map { route in
            let name = "\(method(of: route)) \(route.path.value)"
            let view = route.rule.handlerArgument.flatMap { selector in
                route.call.arguments.first { $0.kind == .name && selector.matches($0) }?.value
            } ?? route.call.decorates
            return SymbolDeclaration(
                name: route.path.value, qualifiedName: name, kind: .route, language: .python,
                filePath: route.file.filePath, range: route.path.range, enclosingSymbol: route.call.decorates,
                signature: view.map { "\(name) → \($0)" }
            )
        }
    }

    /// `GET|POST` from a `methods` argument, the method a decorator such as `app.get` is named after, or `ROUTE`.
    private func method(of route: RouteSite) -> String {
        if let methods = route.call.arguments.first(where: { $0.label == "methods" && $0.kind == .stringList }) {
            return methods.value.split(separator: ",").map { $0.uppercased() }.joined(separator: "|")
        }
        let name = SymbolTable.baseName(of: route.call.callee)
        return Self.httpMethods.contains(name) ? name.uppercased() : "ROUTE"
    }
}
