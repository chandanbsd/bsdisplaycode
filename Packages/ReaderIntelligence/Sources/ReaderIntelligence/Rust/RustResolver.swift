import Foundation

/// Follows Rust names through modules, `use`, scopes, `impl` blocks and the types that the code writes down. It
/// reads only index data: no macro is expanded and nothing is compiled.
///
/// When a value's type is not written anywhere it can read, members with the name are candidates and never a
/// destination.
struct RustResolver: SymbolResolver {
    static let maxDepth = 24

    let table: SymbolTable
    let graph: RustModuleGraph
    /// What the functions of frameworks return.
    let results: FrameworkResults

    func covers(_ language: LanguageID) -> Bool { language == .rust }

    /// What a path can lead to.
    enum Entity: Hashable {
        case module(Int)
        case declaration(SymbolDeclaration)
        case local(RustFileFacts.Binding, file: String)
        case primitive(String)
        /// A name in a crate outside the workspace, by its full path, or a member of what something there gives, such as
        /// `std::env::args().skip`.
        case external(String)
        /// The place where a macro is given a name that nothing declares, so the macro probably declares it.
        case generated(NavigationTarget)
    }

    /// Which names a path can mean. A type, a value and a macro may share one.
    enum Namespace {
        case type
        case call
        case macro
        case any
    }

    /// A place in the source, from where names are looked up.
    struct Site {
        let file: FileIndexSnapshot
        let scope: String
        let offset: Int

        var facts: RustFileFacts { file.rust ?? RustFileFacts() }

        func at(_ offset: Int) -> Site { Site(file: file, scope: scope, offset: offset) }
    }

    func site(of declaration: SymbolDeclaration) -> Site? {
        table.files[declaration.filePath].map {
            Site(file: $0, scope: declaration.enclosingSymbol ?? "", offset: declaration.range.offset)
        }
    }

    // MARK: - Resolving

    func resolve(_ reference: SymbolReference, in file: FileIndexSnapshot) -> ReferenceResolution {
        let site = Site(file: file, scope: reference.enclosingSymbol ?? "", offset: reference.range.offset)
        if let qualifier = reference.qualifier, qualifier.hasSuffix(".") {
            return resolveMember(reference, of: String(qualifier.dropLast()), at: site)
        }
        let namespace: Namespace = switch reference.kind {
        case .typeReference: .type
        case .call: .call
        case .macroUse: .macro
        default: .any
        }
        let qualifier = reference.qualifier.map { $0 == "::" ? [""] : $0.components(separatedBy: "::") } ?? []
        let path = qualifier + [reference.name]
        let found = reference.kind == .importModule
            ? importedEntities(path, at: site) : entities(at: path, namespace, from: site, depth: 0)
        if found.isEmpty, path.count > 1, let candidates = memberCandidates(of: reference, path: path, at: site) {
            return candidates
        }
        return resolution(of: found, for: reference, at: site)
    }

    private func resolution(of entities: [Entity], for reference: SymbolReference, at site: Site) -> ReferenceResolution {
        var seen: Set<String> = []
        let targets = entities.compactMap(target).filter { seen.insert($0.id).inserted }
        if !targets.isEmpty, entities.allSatisfy({ if case .generated = $0 { true } else { false } }) {
            return ReferenceResolution(outcome: .ambiguous(
                targets, reason: "Nothing declares '\(reference.name)' as it is written. This macro is given the name and may generate it."
            ))
        }
        if targets.count == 1 { return ReferenceResolution(outcome: .resolved(targets[0])) }
        if targets.count > 1 {
            return ReferenceResolution(outcome: .ambiguous(
                targets.sorted { ($0.filePath, $0.offset) < ($1.filePath, $1.offset) },
                reason: "Several declarations of '\(reference.name)' match. Conditional compilation can choose between them."
            ))
        }
        for case .external(let path) in entities { return .external(path, name: reference.name) }
        for case .primitive(let name) in entities { return .external("std::primitive::\(name)", name: name) }
        return notFound(reference, at: site)
    }

    /// Says what may bring in a name that was not found: a glob from outside, or a macro.
    private func notFound(_ reference: SymbolReference, at site: Site) -> ReferenceResolution {
        let path = reference.qualifier?.components(separatedBy: "::") ?? []
        let current = graph.module(at: site.scope, in: site.file.filePath)
        let modules = path.isEmpty ? [current].compactMap { $0 } : entities(at: path, .type, from: site, depth: 0).compactMap(\.module)
        let globs = current.map { externalGlobs(in: $0, forMacros: reference.kind == .macroUse) } ?? []
        guard globs.isEmpty else {
            return .unresolved(
                "No declaration for '\(reference.name)' was found. It may come from \(globs.map { "'\($0)::*'" }.joined(separator: " or "))."
            )
        }
        let callsMacros = modules.contains { module in
            graph.modules[module].places.contains { place in
                table.files[place.file]?.rust?.itemMacros.contains { $0.scope == place.scope && $0.hasArguments } == true
            }
        }
        return .unresolved(
            "No declaration for '\(reference.name)' was found where this Rust code can see it."
                + (callsMacros ? " A macro in that module may generate it." : "")
        )
    }

    func target(_ entity: Entity) -> NavigationTarget? {
        switch entity {
        case .declaration(let declaration):
            return NavigationTarget(declaration: declaration)
        case .module(let index):
            return moduleTarget(index)
        case .local(let binding, let file):
            let kind = binding.kind == .typeParameter ? "type parameter" : binding.kind.rawValue
            return NavigationTarget(
                id: "local:\(file):\(binding.range.offset)", title: binding.name,
                subtitle: "\(kind) · \(file):\(binding.range.line)", filePath: file, offset: binding.range.offset,
                line: binding.range.line, symbolKind: .variable, destinationKind: .source(at: file)
            )
        case .generated(let target):
            return target
        case .primitive, .external:
            return nil
        }
    }

    /// An inline module opens where it is declared, and any other at the top of its file.
    private func moduleTarget(_ index: Int) -> NavigationTarget {
        let module = graph.modules[index]
        let declaration = module.scope.isEmpty ? nil : table.files[module.file]?.declarations.first {
            $0.kind == .module && $0.qualifiedName == module.scope
        }
        if let declaration { return NavigationTarget(declaration: declaration) }
        return NavigationTarget(
            id: "module:\(module.file)", title: graph.path(of: index), subtitle: module.file, filePath: module.file, offset: 0,
            line: 1, symbolKind: .module, destinationKind: .source(at: module.file)
        )
    }

    // MARK: - Members

    private func resolveMember(_ reference: SymbolReference, of receiver: String, at site: Site) -> ReferenceResolution {
        let isCall = reference.kind == .call
        if let expression = RustExpression(receiver), let type = type(of: expression, at: site, depth: 0) {
            let members = members(named: reference.name, of: type, isCall: isCall, depth: 0)
            if !members.found.isEmpty {
                let found = resolution(of: members.found.map { .declaration($0.declaration) }, for: reference, at: site)
                guard !members.isCertain, case .resolved(let target) = found.outcome else { return found }
                return ReferenceResolution(outcome: .ambiguous(
                    [target], reason: "'\(name(of: type))' has this method only if it meets the bounds of a trait's implementation."
                ))
            }
            if let external = members.external { return .external(external, name: reference.name) }
            return .unresolved("'\(name(of: type))' declares no '\(reference.name)' that this reader can see.")
        }
        return candidates(for: reference, isCall: isCall)
            ?? .unresolved("The type of the value before '.\(reference.name)' is not written where this reader can follow it.")
    }

    /// Members with the name in any type, for a receiver whose type is not known.
    private func candidates(for reference: SymbolReference, isCall: Bool) -> ReferenceResolution? {
        let found = table.declarations[reference.name].filter { declaration in
            declaration.language == .rust && declaration.enclosingSymbol != nil
                && (isCall ? declaration.kind == .method : declaration.kind == .property)
        }
        guard !found.isEmpty else { return nil }
        let targets = found.sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) }
        return ReferenceResolution(outcome: .ambiguous(
            targets, reason: "The type of the value before '.\(reference.name)' is not known here. These types declare a '\(reference.name)'."
        ))
    }

    /// `T::load` where a type parameter has no bound that declares it.
    private func memberCandidates(of reference: SymbolReference, path: [String], at site: Site) -> ReferenceResolution? {
        let owner = entities(at: path.dropLast(), .type, from: site, depth: 0)
        guard owner.contains(where: { if case .local = $0 { true } else { false } }) else { return nil }
        return candidates(for: reference, isCall: true)
    }

    // MARK: - Hierarchies

    func supertypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        switch declaration.kind {
        case .protocol, .extension:
            return traits(named: declaration.conformances, by: declaration)
        case .struct, .enum:
            return implementations(of: declaration).flatMap { traits(named: $0.declaration.conformances, by: $0.declaration) }
        default:
            return []
        }
    }

    /// The `impl` blocks of a trait, and the traits that extend it.
    func subtypes(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard declaration.kind == .protocol else { return [] }
        return table.subtypes[declaration.name].filter { candidate in
            candidate.language == .rust && candidate.id != declaration.id
                && (candidate.kind == .extension || candidate.kind == .protocol)
                && traits(named: candidate.conformances, by: candidate).contains { $0.id == declaration.id }
        }
    }

    private func traits(named names: [String], by declaration: SymbolDeclaration) -> [SymbolDeclaration] {
        guard let site = site(of: declaration) else { return [] }
        return names.flatMap { name -> [SymbolDeclaration] in
            guard case .path(let path, _)? = RustTypeText(name)?.shape else { return [] }
            return entities(at: path, .type, from: site, depth: 0).compactMap(\.declaration).filter { $0.kind == .protocol }
        }
    }

    func callee(of call: SymbolReference, in file: FileIndexSnapshot) -> SymbolDeclaration? {
        guard case .resolved(let target) = resolve(call, in: file).outcome,
              let declaration = table.declaration(for: target), declaration.kind.isCallable else { return nil }
        return declaration
    }
}

extension RustResolver.Entity {
    var module: Int? {
        if case .module(let index) = self { index } else { nil }
    }

    var declaration: SymbolDeclaration? {
        if case .declaration(let declaration) = self { declaration } else { nil }
    }
}

private extension ReferenceResolution {
    static func external(_ path: String, name: String) -> ReferenceResolution {
        ReferenceResolution(
            outcome: .unresolved(reason: "'\(name)' comes from '\(path)', which is not part of this workspace."),
            external: ExternalSymbolReference(language: .rust, dotted: path)
        )
    }
}
