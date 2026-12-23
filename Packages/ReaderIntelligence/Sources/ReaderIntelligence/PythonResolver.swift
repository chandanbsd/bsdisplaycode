import Foundation

/// A symbol that lives outside the workspace, named by its dotted path: `os.path.join`,
/// `builtins.len`, `django.db.models.Model.objects`. Later changes look these up in the pinned standard
/// library, stubs and dependency sources.
public struct ExternalSymbolReference: Hashable, Codable, Sendable {
    public let language: LanguageID
    public let dotted: String

    public init(language: LanguageID, dotted: String) {
        self.language = language
        self.dotted = dotted
    }
}

/// The result of resolving one reference. `outcome` is the three-way navigation contract. `external` is
/// set when the name leaves the workspace, so the app can offer pinned library source.
public struct ReferenceResolution: Hashable, Sendable {
    public let outcome: NavigationOutcome
    public let external: ExternalSymbolReference?

    public init(outcome: NavigationOutcome, external: ExternalSymbolReference? = nil) {
        self.outcome = outcome
        self.external = external
    }
}

/// Static, import-aware resolution of Python names. It reads only index data. Nothing is imported or run.
///
/// It follows scope (local, enclosing function, module, builtins), imports (absolute, relative, aliased,
/// star), module files and packages, class members through a linearised base-class order, and simple
/// receiver hints. When the evidence does not establish one destination it returns candidates or an
/// explanation and never picks a destination by guessing.
struct PythonResolver {
    let files: [String: FileIndexSnapshot]
    let pythonPaths: Set<String>
    /// Directories that act as import roots, relative to the workspace root. `""` is the workspace root.
    let roots: [String]
    /// Whether a module that no root contains may be matched by a unique path suffix. Library trees turn
    /// this off, since their files are loaded lazily and a suffix match could pick the wrong module.
    let allowsSuffixMatch: Bool
    /// Library trees load files on demand. In that mode a module, submodule or star-import target that is
    /// not loaded yet is reported as `external`, so the loader knows what to fetch next.
    let emitsLoadHints: Bool

    init(
        files: [String: FileIndexSnapshot], pythonPaths: Set<String>, roots: [String] = ["", "src", "lib"],
        allowsSuffixMatch: Bool = true, emitsLoadHints: Bool = false
    ) {
        self.files = files
        self.pythonPaths = pythonPaths
        self.roots = roots
        self.allowsSuffixMatch = allowsSuffixMatch
        self.emitsLoadHints = emitsLoadHints
    }

    // MARK: - Entities

    indirect enum Entity: Hashable {
        case module(path: String)
        case symbol(SymbolDeclaration)
        case local(PythonBinding, file: String)
        case instance(of: SymbolDeclaration)
        /// A directory of modules with no `__init__.py`: a namespace package. It has no file of its own.
        case namespace(directory: String)
        case external(String)
        case unknown
    }

    private static let classKinds: Set<SymbolKind> = [.class, .enum, .protocol, .struct]
    private static let maxDepth = 24

    // MARK: - Entry point

    func resolve(_ reference: SymbolReference, in snapshot: FileIndexSnapshot) -> ReferenceResolution {
        let facts = snapshot.python ?? PythonFileFacts()
        let scope = reference.enclosingSymbol ?? ""

        if let imported = facts.imports.first(where: { $0.memberRange == reference.range }) {
            return outcome(for: importEntities(imported, in: snapshot, depth: 0), reference: reference, snapshot: snapshot)
        }
        if reference.kind == .importModule {
            let (level, prefix) = Self.splitRelative(reference.qualifier ?? "")
            let dotted = prefix.isEmpty ? reference.name : "\(prefix).\(reference.name)"
            return outcome(
                for: moduleEntities(dotted: dotted, level: level, from: snapshot.filePath, absoluteFallback: true),
                reference: reference, snapshot: snapshot
            )
        }
        guard let qualifier = reference.qualifier else {
            let found = lookupName(reference.name, scope: scope, offset: reference.range.offset, in: snapshot, depth: 0)
            return outcome(for: found, reference: reference, snapshot: snapshot)
        }
        if qualifier == PythonIndexer.unknownReceiver {
            return memberCandidates(named: reference.name, reason: "The receiver's type is not known statically.")
        }

        let parts = qualifier.split(separator: ".").map(String.init)
        var current = receiverEntities(head: parts[0], scope: scope, offset: reference.range.offset, in: snapshot)
        for part in parts.dropFirst() {
            current = members(of: current, named: part, depth: 0)
        }
        let found = members(of: current, named: reference.name, depth: 0)
        return outcome(for: found, reference: reference, snapshot: snapshot, receiverUnknown: found.contains(.unknown))
    }

    /// Resolves a dotted module and an attribute path (`pkg.cli`, `main` or `App.run`) to a declaration, as
    /// an entry point or other string-named target. `file` is the manifest that names it.
    func resolveObject(module: String, attribute: String?, from file: String) -> ReferenceResolution {
        var current = moduleEntities(dotted: module, level: 0, from: file, absoluteFallback: true)
        let components = attribute?.split(separator: ".").map(String.init) ?? []
        for component in components { current = members(of: current, named: component, depth: 0) }
        let name = components.last ?? module.split(separator: ".").last.map(String.init) ?? module
        let reference = SymbolReference(name: name, filePath: file, range: SourceRange(offset: 0, length: 0, line: 1, column: 1))
        let anchor = FileIndexSnapshot(filePath: file, language: .python, contentHash: "")
        return outcome(for: current, reference: reference, snapshot: anchor)
    }

    // MARK: - Names

    /// The entities a plain name denotes at `offset` inside `scope`, following Python's LEGB order.
    func lookupName(
        _ name: String, scope: String, offset: Int, in snapshot: FileIndexSnapshot, depth: Int
    ) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        let facts = snapshot.python ?? PythonFileFacts()
        var chain: [String] = []
        var cursor = scope
        while true {
            chain.append(cursor)
            if cursor.isEmpty { break }
            cursor = cursor.contains(".") ? String(cursor[..<cursor.lastIndex(of: ".")!]) : ""
        }

        for (position, candidate) in chain.enumerated() {
            // A class body's names are not visible from the functions nested in it.
            if position > 0, isClass(candidate, in: snapshot) { continue }
            var found: [Entity] = []

            let declared = snapshot.declarations.filter {
                $0.name == name && ($0.enclosingSymbol ?? "") == candidate
            }
            found.append(contentsOf: declared.map { Entity.symbol($0) })

            if declared.isEmpty,
               let binding = facts.bindings
                   .filter({ $0.name == name && $0.scope == candidate && $0.isVisible(atOffset: offset) })
                   .min(by: { $0.range.offset < $1.range.offset }) {
                found.append(.local(binding, file: snapshot.filePath))
            }
            for imported in facts.imports where imported.scope == candidate && imported.localName == name {
                found.append(contentsOf: importEntities(imported, in: snapshot, depth: depth + 1))
            }
            if candidate.isEmpty && found.isEmpty {
                for star in facts.imports where star.isStar && star.scope.isEmpty {
                    found.append(contentsOf: starMembers(star, named: name, in: snapshot, depth: depth + 1))
                }
            }
            if !found.isEmpty { return unique(found) }
        }
        if PythonBuiltins.names.contains(name) { return [.external("builtins.\(name)")] }
        return []
    }

    func isClass(_ qualified: String, in snapshot: FileIndexSnapshot) -> Bool {
        snapshot.declarations.contains { $0.qualifiedName == qualified && Self.classKinds.contains($0.kind) }
    }

    func receiverEntities(head: String, scope: String, offset: Int, in snapshot: FileIndexSnapshot) -> [Entity] {
        // `self` and `cls` (or whatever the method calls its first parameter) are the enclosing class.
        if let owner = enclosingClassDeclaration(of: scope, in: snapshot),
           let function = snapshot.declarations.first(where: { $0.qualifiedName == scope }),
           function.enclosingSymbol == owner.qualifiedName,
           let first = snapshot.python?.bindings
               .filter({ $0.kind == .parameter && $0.scope == scope }).min(by: { $0.range.offset < $1.range.offset }),
           first.name == head, !function.modifiers.contains("@staticmethod") {
            return [.instance(of: owner)]
        }
        return lookupName(head, scope: scope, offset: offset, in: snapshot, depth: 0)
    }

    func enclosingClassDeclaration(of scope: String, in snapshot: FileIndexSnapshot) -> SymbolDeclaration? {
        var cursor = scope
        while !cursor.isEmpty {
            if let declaration = snapshot.declarations.first(where: {
                $0.qualifiedName == cursor && Self.classKinds.contains($0.kind)
            }) { return declaration }
            cursor = cursor.contains(".") ? String(cursor[..<cursor.lastIndex(of: ".")!]) : ""
        }
        return nil
    }

    // MARK: - Imports and modules

    func importEntities(_ imported: PythonImport, in snapshot: FileIndexSnapshot, depth: Int) -> [Entity] {
        guard depth < Self.maxDepth, !imported.isStar else { return [] }
        guard let member = imported.member else {
            let dotted = imported.bindsTopLevelOnly
                ? String(imported.module.split(separator: ".").first ?? "") : imported.module
            return moduleEntities(dotted: dotted, level: imported.level, from: snapshot.filePath, absoluteFallback: true)
        }
        let modules = moduleEntities(
            dotted: imported.module, level: imported.level, from: snapshot.filePath, absoluteFallback: true
        )
        var found: [Entity] = []
        for module in modules {
            switch module {
            case .module(let path):
                found.append(contentsOf: moduleMembers(path: path, named: member, depth: depth + 1))
            case .external(let dotted):
                found.append(.external("\(dotted).\(member)"))
            case .namespace:
                found.append(contentsOf: members(of: [module], named: member, depth: depth + 1))
            default:
                break
            }
        }
        return unique(found)
    }

    /// Names a module offers: its own declarations, names it imports, star imports and submodules.
    func moduleMembers(path: String, named name: String, depth: Int) -> [Entity] {
        guard depth < Self.maxDepth, let snapshot = files[path] else { return [] }
        let facts = snapshot.python ?? PythonFileFacts()
        var found = snapshot.declarations
            .filter { $0.name == name && $0.enclosingSymbol == nil }.map { Entity.symbol($0) }
        if found.isEmpty {
            for imported in facts.imports where imported.scope.isEmpty && imported.localName == name {
                found.append(contentsOf: importEntities(imported, in: snapshot, depth: depth + 1))
            }
        }
        if found.isEmpty {
            for star in facts.imports where star.isStar && star.scope.isEmpty {
                found.append(contentsOf: starMembers(star, named: name, in: snapshot, depth: depth + 1))
            }
        }
        if found.isEmpty, (path as NSString).lastPathComponent.hasPrefix("__init__.") {
            let directory = (path as NSString).deletingLastPathComponent
            for candidate in modulePaths(inDirectory: directory, named: name) { found.append(.module(path: candidate)) }
            if found.isEmpty, emitsLoadHints, let package = dottedName(forStem: directory), !package.isEmpty {
                found.append(.external("\(package).\(name)"))
            }
        }
        return unique(found)
    }

    func starMembers(_ star: PythonImport, named name: String, in snapshot: FileIndexSnapshot, depth: Int) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        var found: [Entity] = []
        for module in moduleEntities(dotted: star.module, level: star.level, from: snapshot.filePath, absoluteFallback: true) {
            if emitsLoadHints, case .external(let dotted) = module {
                found.append(.external("\(dotted).\(name)"))
                continue
            }
            guard case .module(let path) = module, let target = files[path] else { continue }
            let exported = target.python?.allNames
            if let exported {
                guard exported.contains(name) else { continue }
            } else if name.hasPrefix("_") {
                continue
            }
            found.append(contentsOf: moduleMembers(path: path, named: name, depth: depth + 1))
        }
        return found
    }

    /// Workspace files for a dotted module path, or `.external` when none is found.
    func moduleEntities(dotted: String, level: Int, from file: String, absoluteFallback: Bool) -> [Entity] {
        if level > 0 {
            var base = (file as NSString).deletingLastPathComponent
            for _ in 1..<level { base = (base as NSString).deletingLastPathComponent }
            if dotted.isEmpty {
                let initPath = join(base, "__init__")
                if let found = modulePath(initPath) { return [.module(path: found)] }
                if holdsModules(base) { return [.namespace(directory: base)] }
                if absoluteFallback, let name = dottedName(forStem: base), !name.isEmpty { return [.external(name)] }
                return []
            }
            let relative = join(base, dotted.replacingOccurrences(of: ".", with: "/"))
            let found = pathsForModule(relative).map { Entity.module(path: $0) }
            if found.isEmpty, holdsModules(relative) { return [.namespace(directory: relative)] }
            if found.isEmpty, absoluteFallback, let name = dottedName(forStem: relative) { return [.external(name)] }
            return found
        }
        let relativePath = dotted.replacingOccurrences(of: ".", with: "/")
        for root in roots {
            let hits = pathsForModule(join(root, relativePath))
            if !hits.isEmpty { return hits.map { Entity.module(path: $0) } }
        }
        // A directory of modules without `__init__.py` is a namespace package.
        for root in roots where holdsModules(join(root, relativePath)) {
            return [.namespace(directory: join(root, relativePath))]
        }
        // No configured root contains the module. A module whose path ends with the dotted path and is
        // the only one with it is the only workspace file that can be meant.
        let suffixHits = !allowsSuffixMatch ? [] : pythonPaths.filter { path in
            let stem = Self.moduleStem(path)
            return stem == relativePath || stem.hasSuffix("/" + relativePath)
        }
        if !suffixHits.isEmpty { return suffixHits.sorted().map { Entity.module(path: $0) } }
        return absoluteFallback ? [.external(dotted)] : []
    }

    /// Whether any indexed Python file sits somewhere under `directory`.
    func holdsModules(_ directory: String) -> Bool {
        guard !directory.isEmpty else { return false }
        let prefix = directory + "/"
        return pythonPaths.contains { $0.hasPrefix(prefix) }
    }

    /// The dotted module name for a path without extension, relative to the import root that contains it.
    func dottedName(forStem stem: String) -> String? {
        for root in roots.sorted(by: { $0.count > $1.count }) {
            if root.isEmpty { return stem.replacingOccurrences(of: "/", with: ".") }
            if stem == root { return "" }
            if stem.hasPrefix(root + "/") { return String(stem.dropFirst(root.count + 1)).replacingOccurrences(of: "/", with: ".") }
        }
        return nil
    }

    /// Resolves a dotted name such as `os.path.join` against the files in this index: the longest prefix
    /// that is a module file, then the rest as members. A name whose module is not indexed yet comes back
    /// as `external` with the dotted name to load next.
    func resolveDotted(_ dotted: String) -> ReferenceResolution {
        let parts = dotted.split(separator: ".").map(String.init)
        let anchor = FileIndexSnapshot(filePath: "", language: .python, contentHash: "")
        for end in stride(from: parts.count, through: 1, by: -1) {
            let module = parts[0..<end].joined(separator: ".")
            let entities = moduleEntities(dotted: module, level: 0, from: "", absoluteFallback: false)
            guard !entities.isEmpty else { continue }
            var current = entities
            for attribute in parts[end...] { current = members(of: current, named: attribute, depth: 0) }
            let reference = SymbolReference(
                name: parts.last ?? dotted, filePath: "", range: SourceRange(offset: 0, length: 0, line: 1, column: 1)
            )
            return outcome(for: current, reference: reference, snapshot: anchor)
        }
        return ReferenceResolution(
            outcome: .unresolved(reason: "'\(dotted)' is not in the loaded sources."),
            external: ExternalSymbolReference(language: .python, dotted: dotted)
        )
    }

    func pathsForModule(_ basePath: String) -> [String] {
        var results: [String] = []
        if let file = modulePath(basePath) { results.append(file) }
        if let package = modulePath(join(basePath, "__init__")), !results.contains(package) { results.append(package) }
        return results
    }

    func modulePaths(inDirectory directory: String, named name: String) -> [String] {
        pathsForModule(join(directory, name))
    }

    /// `.py` first, then `.pyi`, for a path without extension.
    func modulePath(_ stem: String) -> String? {
        for ext in ["py", "pyi"] where pythonPaths.contains("\(stem).\(ext)") { return "\(stem).\(ext)" }
        return nil
    }

    func join(_ base: String, _ component: String) -> String {
        base.isEmpty ? component : "\(base)/\(component)"
    }

    static func moduleStem(_ path: String) -> String {
        var stem = (path as NSString).deletingPathExtension
        if stem.hasSuffix("/__init__") { stem = String(stem.dropLast("/__init__".count)) }
        return stem
    }

    static func splitRelative(_ text: String) -> (level: Int, rest: String) {
        let dots = text.prefix { $0 == "." }
        return (dots.count, String(text.dropFirst(dots.count)))
    }

    // MARK: - Members

    func members(of entities: [Entity], named name: String, depth: Int) -> [Entity] {
        guard depth < Self.maxDepth else { return [] }
        var found: [Entity] = []
        for entity in entities {
            switch entity {
            case .module(let path):
                found.append(contentsOf: moduleMembers(path: path, named: name, depth: depth + 1))
            case .symbol(let declaration):
                if Self.classKinds.contains(declaration.kind) {
                    found.append(contentsOf: classMembers(declaration, named: name, depth: depth + 1))
                } else {
                    let held = heldEntities(by: declaration.name, scope: declaration.enclosingSymbol ?? "", in: declaration.filePath, depth: depth + 1)
                    found.append(contentsOf: held.isEmpty ? [.unknown] : members(of: held, named: name, depth: depth + 1))
                }
            case .instance(let declaration):
                found.append(contentsOf: classMembers(declaration, named: name, depth: depth + 1))
            case .local(let binding, let file):
                let held = heldEntities(by: binding.name, scope: binding.scope, in: file, depth: depth + 1)
                found.append(contentsOf: held.isEmpty ? [.unknown] : members(of: held, named: name, depth: depth + 1))
            case .namespace(let directory):
                let modules = modulePaths(inDirectory: directory, named: name)
                if !modules.isEmpty {
                    found.append(contentsOf: modules.map { Entity.module(path: $0) })
                } else if holdsModules(join(directory, name)) {
                    found.append(.namespace(directory: join(directory, name)))
                }
            case .external(let dotted):
                found.append(.external("\(dotted).\(name)"))
            case .unknown:
                found.append(.unknown)
            }
        }
        return unique(found)
    }

    /// The classes a variable, parameter or attribute is hinted to hold: workspace classes and external
    /// ones. Empty when there is no hint or it does not resolve to a class.
    func heldEntities(by name: String, scope: String, in file: String, depth: Int) -> [Entity] {
        // A hint can refer to itself (`x = x.replace(...)`), so every hop spends depth.
        guard depth < Self.maxDepth, let snapshot = files[file],
              let hint = snapshot.python?.valueHints.first(where: { $0.name == name && $0.scope == scope }) else { return [] }
        let parts = hint.typeName.split(separator: ".").map(String.init)
        var current = lookupName(parts[0], scope: scope, offset: hint.range.offset, in: snapshot, depth: depth + 1)
        for part in parts.dropFirst() { current = members(of: current, named: part, depth: depth + 1) }
        let classes = current.filter { entity in
            switch entity {
            case .symbol(let declaration): return Self.classKinds.contains(declaration.kind)
            case .external: return true
            default: return false
            }
        }
        return classes.count == 1 ? classes : []
    }

    /// Looks a member up the base-class order. A member missing from every workspace class resolves to
    /// the external base that may provide it, or to `.unknown` when a base cannot be resolved at all.
    func classMembers(_ declaration: SymbolDeclaration, named name: String, depth: Int) -> [Entity] {
        let order = linearize(declaration, resolutionDepth: depth)
        for owner in order.classes {
            let hits = files[owner.filePath]?.declarations.filter {
                $0.name == name && $0.enclosingSymbol == owner.qualifiedName
            } ?? []
            if !hits.isEmpty {
                return hits.map { hit -> Entity in .symbol(hit) }
            }
        }
        var result: [Entity] = order.externalBases.map { Entity.external("\($0).\(name)") }
        if order.hasUnresolvedBase { result.append(.unknown) }
        return result
    }

    struct Linearization {
        var classes: [SymbolDeclaration]
        var externalBases: [String]
        var hasUnresolvedBase: Bool
    }

    /// C3 linearisation of the workspace classes above `declaration`. Falls back to depth-first order when
    /// the hierarchy has no consistent C3 order.
    func linearize(_ declaration: SymbolDeclaration, resolutionDepth: Int = 0) -> Linearization {
        var externals: [String] = []
        var unresolved = false
        var visiting: Set<String> = []

        func bases(of declaration: SymbolDeclaration) -> [SymbolDeclaration] {
            guard let snapshot = files[declaration.filePath] else { return [] }
            var result: [SymbolDeclaration] = []
            for text in declaration.conformances {
                let base = text.split(separator: ".").map(String.init)
                guard let head = base.first else { continue }
                if base.count == 1, ["object", "Generic", "Protocol"].contains(head) { continue }
                guard resolutionDepth < Self.maxDepth else { unresolved = true; continue }
                var current = lookupName(
                    head, scope: declaration.enclosingSymbol ?? "", offset: declaration.range.offset, in: snapshot,
                    depth: resolutionDepth + 1
                )
                for part in base.dropFirst() { current = members(of: current, named: part, depth: resolutionDepth + 1) }
                let classes = current.compactMap { entity -> SymbolDeclaration? in
                    if case .symbol(let candidate) = entity, Self.classKinds.contains(candidate.kind) { return candidate }
                    return nil
                }
                let outside = current.compactMap { entity -> String? in
                    if case .external(let dotted) = entity { return dotted }
                    return nil
                }
                if classes.count == 1 {
                    result.append(classes[0])
                } else if let first = outside.first, classes.isEmpty {
                    if !externals.contains(first) { externals.append(first) }
                } else {
                    unresolved = true
                }
            }
            return result
        }

        func merge(_ sequences: [[SymbolDeclaration]]) -> [SymbolDeclaration]? {
            var sequences = sequences.filter { !$0.isEmpty }
            var result: [SymbolDeclaration] = []
            while !sequences.isEmpty {
                guard let candidate = sequences.map({ $0[0] }).first(where: { head in
                    !sequences.contains { $0.dropFirst().contains(head) }
                }) else { return nil }
                result.append(candidate)
                sequences = sequences.map { $0.first == candidate ? Array($0.dropFirst()) : $0 }.filter { !$0.isEmpty }
            }
            return result
        }

        func linear(_ current: SymbolDeclaration, depth: Int) -> [SymbolDeclaration] {
            guard depth < Self.maxDepth, visiting.insert(current.id).inserted else { return [current] }
            defer { visiting.remove(current.id) }
            let parents = bases(of: current)
            let parentLinearizations = parents.map { linear($0, depth: depth + 1) }
            if let merged = merge(parentLinearizations + [parents]) { return [current] + merged }
            var seen: Set<String> = [current.id]
            var order = [current]
            for chain in parentLinearizations {
                for item in chain where seen.insert(item.id).inserted { order.append(item) }
            }
            return order
        }

        let classes = linear(declaration, depth: 0)
        return Linearization(classes: classes, externalBases: externals, hasUnresolvedBase: unresolved)
    }

    // MARK: - Candidates and outcomes

    /// Class members named `name`, offered as possible matches when the receiver cannot be established.
    func memberCandidates(named name: String, reason: String) -> ReferenceResolution {
        var found: [SymbolDeclaration] = []
        for snapshot in files.values where snapshot.language == .python {
            for declaration in snapshot.declarations where declaration.name == name {
                guard let owner = declaration.enclosingSymbol,
                      snapshot.declarations.contains(where: { $0.qualifiedName == owner && Self.classKinds.contains($0.kind) })
                else { continue }
                found.append(declaration)
            }
        }
        guard !found.isEmpty else {
            return ReferenceResolution(outcome: .unresolved(
                reason: "\(reason) No class in the workspace declares a member named '\(name)'."
            ))
        }
        let targets = found.sorted(by: Self.declarationOrder).map { target(for: $0) }
        return ReferenceResolution(outcome: .ambiguous(
            targets, reason: "\(reason) These classes declare a member named '\(name)'."
        ))
    }

    func outcome(
        for entities: [Entity], reference: SymbolReference, snapshot: FileIndexSnapshot, receiverUnknown: Bool = false
    ) -> ReferenceResolution {
        var targets: [NavigationTarget] = []
        var externals: [String] = []
        // `@overload` declarations are signatures. When the real definition is also there, it is the one.
        var candidates = unique(entities)
        func isOverload(_ entity: Entity) -> Bool {
            guard case .symbol(let declaration) = entity else { return false }
            return declaration.modifiers.contains { $0 == "@overload" || $0.hasSuffix(".overload") }
        }
        if candidates.contains(where: isOverload), candidates.contains(where: { entity in
            if case .symbol = entity { return !isOverload(entity) }
            return false
        }) {
            candidates.removeAll(where: isOverload)
        }
        for entity in candidates {
            switch entity {
            case .module(let path):
                targets.append(NavigationTarget(
                    id: "module:\(path)", title: Self.moduleStem(path).replacingOccurrences(of: "/", with: "."),
                    subtitle: path, filePath: path, offset: 0, line: 1, symbolKind: .module,
                    destinationKind: path.hasSuffix(".pyi") ? .interface : .workspaceSource
                ))
            case .symbol(let declaration), .instance(let declaration):
                targets.append(target(for: declaration))
            case .local(let binding, let file):
                targets.append(NavigationTarget(
                    id: "local:\(file):\(binding.range.offset)", title: binding.name,
                    subtitle: "\(binding.kind.rawValue) · \(file):\(binding.range.line)", filePath: file,
                    offset: binding.range.offset, line: binding.range.line, symbolKind: .variable
                ))
            case .external(let dotted):
                externals.append(dotted)
            case .namespace, .unknown:
                break
            }
        }
        var seen = Set<String>()
        targets = targets.filter { seen.insert($0.id).inserted }
        if targets.count == 1, !receiverUnknown {
            return ReferenceResolution(outcome: .resolved(targets[0]))
        }
        if !targets.isEmpty {
            let reason = targets.count == 1
                ? "The receiver's type is not fully known, so this is a possible match."
                : "Several declarations of '\(reference.name)' match."
            return ReferenceResolution(outcome: .ambiguous(
                targets.sorted { $0.filePath == $1.filePath ? $0.offset < $1.offset : $0.filePath < $1.filePath },
                reason: reason
            ))
        }
        if let dotted = externals.first {
            let external = ExternalSymbolReference(language: .python, dotted: dotted)
            return ReferenceResolution(
                outcome: .unresolved(reason: "'\(reference.name)' comes from '\(dotted)', which is not part of this workspace."),
                external: external
            )
        }
        if receiverUnknown, reference.qualifier != nil {
            return memberCandidates(named: reference.name, reason: "The receiver's type is not known statically.")
        }
        return ReferenceResolution(outcome: .unresolved(
            reason: "No declaration for '\(reference.name)' was found where this Python code can see it."
        ))
    }

    func target(for declaration: SymbolDeclaration) -> NavigationTarget {
        NavigationTarget(
            declaration: declaration,
            destinationKind: declaration.filePath.hasSuffix(".pyi") ? .interface : .workspaceSource
        )
    }

    static func declarationOrder(_ a: SymbolDeclaration, _ b: SymbolDeclaration) -> Bool {
        a.filePath == b.filePath ? a.range.offset < b.range.offset : a.filePath.localizedStandardCompare(b.filePath) == .orderedAscending
    }

    func unique(_ entities: [Entity]) -> [Entity] {
        var seen = Set<Entity>()
        return entities.filter { seen.insert($0).inserted }
    }
}

/// Names that Python provides without an import. They resolve to the `builtins` stub, not to the workspace.
enum PythonBuiltins {
    static let names: Set<String> = [
        "abs", "aiter", "all", "anext", "any", "ascii", "bin", "bool", "breakpoint", "bytearray", "bytes",
        "callable", "chr", "classmethod", "compile", "complex", "copyright", "credits", "delattr", "dict", "dir",
        "divmod", "enumerate", "eval", "exec", "exit", "filter", "float", "format", "frozenset", "getattr",
        "globals", "hasattr", "hash", "help", "hex", "id", "input", "int", "isinstance", "issubclass", "iter",
        "len", "license", "list", "locals", "map", "max", "memoryview", "min", "next", "object", "oct", "open",
        "ord", "pow", "print", "property", "quit", "range", "repr", "reversed", "round", "set", "setattr",
        "slice", "sorted", "staticmethod", "str", "sum", "super", "tuple", "type", "vars", "zip",
        "__import__", "__build_class__", "__debug__", "Ellipsis", "NotImplemented",
        "BaseException", "BaseExceptionGroup", "Exception", "ExceptionGroup", "GeneratorExit", "KeyboardInterrupt",
        "SystemExit", "ArithmeticError", "AssertionError", "AttributeError", "BlockingIOError", "BrokenPipeError",
        "BufferError", "BytesWarning", "ChildProcessError", "ConnectionAbortedError", "ConnectionError",
        "ConnectionRefusedError", "ConnectionResetError", "DeprecationWarning", "EOFError", "EncodingWarning",
        "EnvironmentError", "FileExistsError", "FileNotFoundError", "FloatingPointError", "FutureWarning",
        "IOError", "ImportError", "ImportWarning", "IndentationError", "IndexError", "InterruptedError",
        "IsADirectoryError", "KeyError", "LookupError", "MemoryError", "ModuleNotFoundError", "NameError",
        "NotADirectoryError", "NotImplementedError", "OSError", "OverflowError", "PendingDeprecationWarning",
        "PermissionError", "ProcessLookupError", "PythonFinalizationError", "RecursionError", "ReferenceError",
        "ResourceWarning", "RuntimeError", "RuntimeWarning", "StopAsyncIteration", "StopIteration", "SyntaxError",
        "SyntaxWarning", "SystemError", "TabError", "TimeoutError", "TypeError", "UnboundLocalError",
        "UnicodeDecodeError", "UnicodeEncodeError", "UnicodeError", "UnicodeTranslateError", "UnicodeWarning",
        "UserWarning", "ValueError", "Warning", "ZeroDivisionError",
    ]
}
