import Foundation

/// Follows data-only framework relations from a literal in a call to the declaration or file it names.
/// A relation applies only when the call resolves to the callee the rule names, so a project's own function
/// with the same last name is never mistaken for the framework's.
extension WorkspaceIndex {
    private static let httpMethods: Set<String> = ["get", "post", "put", "delete", "patch", "head", "options", "trace"]

    // MARK: Following a literal

    /// The outcome of following the string literal at `offset`, or `nil` when no rule applies to it, so
    /// the caller can fall back to ordinary navigation.
    public func resolveFrameworkRelation(
        at offset: Int, in filePath: String, rules: [FrameworkRelationRule], workspaceFiles: [String]
    ) -> NavigationOutcome? {
        guard !rules.isEmpty, let snapshot = filesByPath[filePath], snapshot.language == .python,
              let facts = snapshot.python else { return nil }
        let resolver = pythonResolver()
        for site in facts.callSites {
            guard let argument = site.arguments.first(where: {
                $0.kind != .name && offset >= $0.range.offset && offset <= $0.range.offset + $0.range.length
            }), let callee = calleeName(of: site, in: snapshot, resolver: resolver) else { continue }
            let matching = rules.filter { $0.callees.contains(callee) && $0.argument.matches(argument) }
            guard !matching.isEmpty else { continue }
            return evaluate(
                matching, site: site, argument: argument, snapshot: snapshot, resolver: resolver,
                rules: rules, workspaceFiles: workspaceFiles
            )
        }
        return nil
    }

    /// The dotted name a call resolves to outside the workspace, such as `flask.Flask.route`.
    private func calleeName(of site: PythonCallSite, in snapshot: FileIndexSnapshot, resolver: PythonResolver) -> String? {
        guard let reference = snapshot.references.first(where: {
            $0.range.offset == site.calleeRange.offset && $0.range.length == site.calleeRange.length
        }) else { return nil }
        return resolver.resolve(reference, in: snapshot).external?.dotted
    }

    private func evaluate(
        _ matching: [FrameworkRelationRule], site: PythonCallSite, argument: PythonCallArgument,
        snapshot: FileIndexSnapshot, resolver: PythonResolver, rules: [FrameworkRelationRule], workspaceFiles: [String]
    ) -> NavigationOutcome {
        var targets: [NavigationTarget] = []
        var reasons: [String] = []
        var seen = Set<String>()
        func add(_ found: [NavigationTarget]) {
            for target in found where seen.insert(target.id).inserted { targets.append(target) }
        }

        for rule in matching {
            switch rule.kind {
            case .resource:
                let result = resourceTargets(rule, value: argument.value, workspaceFiles: workspaceFiles)
                add(result.targets)
                if let reason = result.reason { reasons.append(reason) }
            case .symbol:
                let result = symbolTargets(rule, value: argument.value, fromFile: snapshot.filePath, resolver: resolver)
                add(result.targets)
                if let reason = result.reason { reasons.append(reason) }
            case .module:
                let entities = resolver.moduleEntities(dotted: argument.value, level: 0, from: snapshot.filePath, absoluteFallback: false)
                add(entities.compactMap { entity -> NavigationTarget? in
                    guard case .module(let path) = entity else { return nil }
                    return moduleTarget(path)
                })
                if entities.isEmpty { reasons.append("No module '\(argument.value)' was found in the workspace.") }
            case .table:
                let result = tableTargets(value: argument.value, resolver: resolver)
                add(result.targets)
                if let reason = result.reason { reasons.append(reason) }
            case .endpoint:
                let result = endpointTargets(rule, value: argument.value, rules: rules, resolver: resolver)
                add(result.targets)
                if let reason = result.reason { reasons.append(reason) }
            case .route:
                let result = routeTargets(rule, site: site, snapshot: snapshot, resolver: resolver)
                add(result.targets)
                if let reason = result.reason { reasons.append(reason) }
            }
        }

        if targets.count == 1 { return .resolved(targets[0]) }
        if targets.count > 1 {
            return .ambiguous(
                targets.sorted { $0.filePath == $1.filePath ? $0.offset < $1.offset : $0.filePath < $1.filePath },
                reason: "Several declarations match '\(argument.value)'."
            )
        }
        return .unresolved(reason: reasons.first ?? "Nothing in the workspace matches '\(argument.value)'.")
    }

    // MARK: Kinds

    private typealias Found = (targets: [NavigationTarget], reason: String?)

    private func resourceTargets(_ rule: FrameworkRelationRule, value: String, workspaceFiles: [String]) -> Found {
        if value.isEmpty || value.contains("*") || value.contains("..") || value.hasPrefix("/") || value.contains("\\") {
            return ([], "Blocked unsafe path value '\(value)' outside the workspace.")
        }
        let transformed = rule.transforms.reduce(value) { current, transform in
            switch transform {
            case .identity: current
            case .dotsToSlashes: current.replacingOccurrences(of: ".", with: "/")
            case .lowercase: current.lowercased()
            case .uppercase: current.uppercased()
            }
        }
        var targets: [NavigationTarget] = []
        var seen = Set<String>()
        for pattern in rule.targetPatterns {
            let expanded = pattern.replacingOccurrences(of: "{value}", with: transformed)
            for path in FrameworkRuleEngine.glob(expanded, in: workspaceFiles) where seen.insert(path).inserted {
                targets.append(NavigationTarget(
                    id: "fw:\(rule.id):\(path)", title: (path as NSString).lastPathComponent,
                    subtitle: "\(rule.description) · \(path)", filePath: path, offset: 0, line: 1,
                    symbolKind: .resource, destinationKind: rule.destinationKind
                ))
            }
        }
        return (targets, targets.isEmpty ? "No file for '\(value)' was found under a templates folder in the workspace." : nil)
    }

    private func symbolTargets(_ rule: FrameworkRelationRule, value: String, fromFile: String, resolver: PythonResolver) -> Found {
        let parts = value.split(separator: ".").map(String.init)
        guard let name = parts.last, !name.isEmpty, name != "self" else {
            return ([], "'\(value)' does not name a declaration.")
        }
        var kinds: Set<SymbolKind> = []
        if rule.symbolKinds.contains(where: { [.class, .struct, .enum, .protocol].contains($0) }) { kinds.formUnion([.class, .struct, .enum, .protocol]) }
        if rule.symbolKinds.contains(.function) { kinds.formUnion([.function]) }
        if rule.symbolKinds.contains(.variable) { kinds.insert(.variable) }
        var candidates = (declarationsByName[name] ?? []).filter {
            $0.language == .python && $0.enclosingSymbol == nil && kinds.contains($0.kind)
        }
        let prefix = parts.dropLast()
        if !prefix.isEmpty {
            // `shop.Order` and `shop.models.Order` name the class by the app and module it is in.
            candidates = candidates.filter { declaration in
                var remaining = prefix[...]
                for component in PythonResolver.moduleStem(declaration.filePath).split(separator: "/").map(String.init) {
                    if let next = remaining.first, next == component { remaining = remaining.dropFirst() }
                }
                return remaining.isEmpty
            }
        } else {
            let sameFile = candidates.filter { $0.filePath == fromFile }
            if !sameFile.isEmpty { candidates = sameFile }
        }
        guard !candidates.isEmpty else { return ([], "No class named '\(value)' was found in the workspace.") }
        return (candidates.sorted(by: PythonResolver.declarationOrder).map { resolver.target(for: $0) }, nil)
    }

    private func tableTargets(value: String, resolver: PythonResolver) -> Found {
        let parts = value.split(separator: ".").map(String.init)
        guard parts.count >= 1 else { return ([], "'\(value)' does not name a table.") }
        let table = parts.count >= 2 ? parts[parts.count - 2] : parts[0]
        let column = parts.count >= 2 ? parts.last : nil
        var classes: [SymbolDeclaration] = []
        for snapshot in filesByPath.values where snapshot.language == .python {
            for constant in snapshot.python?.stringConstants ?? [] where constant.name == "__tablename__" && constant.value == table {
                if let declaration = snapshot.declarations.first(where: { $0.qualifiedName == constant.scope }) { classes.append(declaration) }
            }
        }
        guard !classes.isEmpty else {
            return ([], "No class sets `__tablename__ = \"\(table)\"` in the workspace.")
        }
        guard let column else { return (classes.sorted(by: PythonResolver.declarationOrder).map { resolver.target(for: $0) }, nil) }
        var columns: [SymbolDeclaration] = []
        for declaration in classes {
            columns.append(contentsOf: (filesByPath[declaration.filePath]?.declarations ?? []).filter {
                $0.name == column && $0.enclosingSymbol == declaration.qualifiedName
            })
        }
        guard !columns.isEmpty else {
            return ([], "Table '\(table)' is declared, but its class has no column named '\(column)'.")
        }
        return (columns.sorted(by: PythonResolver.declarationOrder).map { resolver.target(for: $0) }, nil)
    }

    private func endpointTargets(_ rule: FrameworkRelationRule, value: String, rules: [FrameworkRelationRule], resolver: PythonResolver) -> Found {
        // `bp.detail`, `shop:detail` and `detail` all name the endpoint `detail`.
        let name = value.split(whereSeparator: { $0 == ":" || $0 == "." }).last.map(String.init) ?? value
        guard !name.isEmpty else { return ([], "'\(value)' does not name an endpoint.") }
        var targets: [NavigationTarget] = []
        for entry in routeSites(rules: rules) {
            if let label = rule.routeLabel {
                guard let labelled = entry.site.arguments.first(where: { $0.label == label && $0.kind == .string }), labelled.value == name else { continue }
                targets.append(NavigationTarget(
                    id: "fw:\(rule.id):\(entry.snapshot.filePath):\(labelled.range.offset)", title: name,
                    subtitle: "\(rule.description) · \(entry.snapshot.filePath):\(labelled.range.line)",
                    filePath: entry.snapshot.filePath, offset: labelled.range.offset, line: labelled.range.line,
                    symbolKind: .route
                ))
            } else if let decorated = entry.site.decorates,
                      let declaration = entry.snapshot.declarations.first(where: { $0.qualifiedName == decorated }),
                      declaration.name == name {
                targets.append(resolver.target(for: declaration))
            }
        }
        return (targets, targets.isEmpty ? "No route handler or route is named '\(name)' in the workspace." : nil)
    }

    private func routeTargets(_ rule: FrameworkRelationRule, site: PythonCallSite, snapshot: FileIndexSnapshot, resolver: PythonResolver) -> Found {
        guard let selector = rule.handlerArgument else {
            guard let decorated = site.decorates,
                  let declaration = snapshot.declarations.first(where: { $0.qualifiedName == decorated }) else {
                return ([], "This route does not decorate a function in the workspace.")
            }
            return ([resolver.target(for: declaration)], nil)
        }
        guard let handler = site.arguments.first(where: { $0.kind == .name && selector.matches($0) }) else {
            return ([], "This route's view is not a plain name, such as `include(...)` or a lambda. Follow the string inside it instead.")
        }
        var segments = handler.segments
        var value = handler.value
        for suffix in rule.stripSuffixes where value.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count))
            segments = Array(segments.dropLast(suffix.split(separator: ".").count))
        }
        guard let last = segments.last,
              let reference = snapshot.references.first(where: { $0.range.offset == last.offset && $0.range.length == last.length }) else {
            return ([], "The view '\(value)' could not be read.")
        }
        let resolution = resolver.resolve(reference, in: snapshot)
        switch resolution.outcome {
        case .resolved(let target): return ([target], nil)
        case .ambiguous(let targets, _): return (targets, nil)
        case .unresolved(let reason): return ([], reason)
        }
    }

    private func moduleTarget(_ path: String) -> NavigationTarget {
        NavigationTarget(
            id: "module:\(path)", title: PythonResolver.moduleStem(path).replacingOccurrences(of: "/", with: "."),
            subtitle: path, filePath: path, offset: 0, line: 1, symbolKind: .module
        )
    }

    // MARK: Routes

    /// Call sites that a route rule applies to, with the rule that matched.
    func routeSites(rules: [FrameworkRelationRule]) -> [(site: PythonCallSite, snapshot: FileIndexSnapshot, rule: FrameworkRelationRule)] {
        let routeRules = rules.filter { $0.kind == .route }
        guard !routeRules.isEmpty else { return [] }
        let lastNames = Set(routeRules.flatMap(\.callees).compactMap { $0.split(separator: ".").last.map(String.init) })
        let resolver = pythonResolver()
        var result: [(PythonCallSite, FileIndexSnapshot, FrameworkRelationRule)] = []
        for snapshot in filesByPath.values where snapshot.language == .python {
            for site in snapshot.python?.callSites ?? [] {
                guard let last = site.callee.split(separator: ".").last, lastNames.contains(String(last)),
                      let callee = calleeName(of: site, in: snapshot, resolver: resolver) else { continue }
                for rule in routeRules where rule.callees.contains(callee) {
                    guard site.arguments.contains(where: { rule.argument.matches($0) && $0.kind == .string }) else { continue }
                    result.append((site, snapshot, rule))
                }
            }
        }
        return result.sorted {
            $0.1.filePath == $1.1.filePath ? $0.0.calleeRange.offset < $1.0.calleeRange.offset : $0.1.filePath < $1.1.filePath
        }
    }

    /// One `route` symbol for each route the rules find, named by its method and path and located at the
    /// route's string, so symbol search can find a route by its URL.
    public func frameworkRoutes(rules: [FrameworkRelationRule]) -> [SymbolDeclaration] {
        var routes: [SymbolDeclaration] = []
        for entry in routeSites(rules: rules) {
            guard let path = entry.site.arguments.first(where: { entry.rule.argument.matches($0) && $0.kind == .string }) else { continue }
            let last = entry.site.callee.split(separator: ".").last.map(String.init) ?? ""
            var method = Self.httpMethods.contains(last) ? last.uppercased() : "ROUTE"
            if let methods = entry.site.arguments.first(where: { $0.label == "methods" && $0.kind == .stringList }) {
                method = methods.value.split(separator: ",").map { $0.uppercased() }.joined(separator: "|")
            }
            var handler = entry.site.decorates ?? ""
            if let selector = entry.rule.handlerArgument,
               let view = entry.site.arguments.first(where: { $0.kind == .name && selector.matches($0) }) {
                handler = view.value
            }
            routes.append(SymbolDeclaration(
                name: path.value, qualifiedName: "\(method) \(path.value)", kind: .route, language: .python,
                filePath: entry.snapshot.filePath, range: path.range, enclosingSymbol: entry.site.decorates,
                signature: handler.isEmpty ? nil : "\(method) \(path.value) → \(handler)"
            ))
        }
        return routes
    }
}
