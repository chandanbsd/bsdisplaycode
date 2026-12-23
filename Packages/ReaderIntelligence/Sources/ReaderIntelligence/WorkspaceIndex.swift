import CryptoKit
import Foundation

/// Persisted snapshot envelope stored on disk per workspace revision.
public struct PersistedWorkspaceIndex: Codable, Sendable {
    /// 3: added the Java context. 4: references are stored compactly and the file is compressed.
    public static let currentSchemaVersion = 4

    public let schemaVersion: Int
    public let workspaceKey: String
    public let revision: String
    public let files: [FileIndexSnapshot]

    public init(workspaceKey: String, revision: String, files: [FileIndexSnapshot]) {
        self.schemaVersion = Self.currentSchemaVersion
        self.workspaceKey = workspaceKey
        self.revision = revision
        self.files = files
    }
}

/// Entries grouped by name, and under each name by the file they came from. A name such as `run` or
/// `__init__` can have tens of thousands of entries in a large project, so taking one file out must touch
/// only that file's entries and never scan the rest.
struct NameIndex<Element> {
    private var buckets: [String: [String: [Element]]] = [:]

    var names: Dictionary<String, [String: [Element]]>.Keys { buckets.keys }

    /// Everything filed under `name`, in a stable order (by file).
    subscript(name: String) -> [Element]? {
        guard let files = buckets[name], !files.isEmpty else { return nil }
        if files.count == 1 { return files.values.first }
        return files.keys.sorted().flatMap { files[$0] ?? [] }
    }

    mutating func insert(_ element: Element, name: String, file: String) {
        buckets[name, default: [:]][file, default: []].append(element)
    }

    mutating func remove(file: String, names: some Sequence<String>) {
        for name in Set(names) {
            guard var files = buckets[name] else { continue }
            files[file] = nil
            buckets[name] = files.isEmpty ? nil : files
        }
    }

    mutating func removeAll() { buckets.removeAll() }
}

/// Incremental, bounded-memory workspace index shared across all language providers.
/// Never guesses on ambiguous references: returns `.ambiguous` or `.unresolved` with context.
public actor WorkspaceIndex {
    var filesByPath: [String: FileIndexSnapshot] = [:]
    private var accessOrder: [String] = []
    var declarationsByName = NameIndex<SymbolDeclaration>()
    var referencesByName = NameIndex<SymbolReference>()
    private var conformersByTypeName = NameIndex<SymbolDeclaration>()
    private var pythonPaths: Set<String> = []
    private var pythonRoots: [String] = ["", "src", "lib"]
    private var pythonSuffixMatch = true
    private var pythonLoadHints = false

    private var visibility = JavaVisibility([], sources: [:])

    public func setJavaProjects(_ projects: [JavaProject], sources: [String: String]) {
        visibility = JavaVisibility(projects, sources: sources)
    }

    public let maxCachedFiles: Int

    public init(maxCachedFiles: Int = 5_000) {
        self.maxCachedFiles = max(1, maxCachedFiles)
    }

    public static func contentHash(of source: String) -> String {
        let digest = SHA256.hash(data: Data(source.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public func javaRelationships(schemas: [String: String]) -> [JavaRelationship] {
        JavaFrameworks.relationships(filesByPath.values.filter { $0.language == .java && !$0.filePath.hasPrefix("/") }, schemas: schemas)
    }

    public var indexedFileCount: Int {
        filesByPath.count
    }

    public func snapshot(for filePath: String) -> FileIndexSnapshot? {
        filesByPath[filePath]
    }

    public func needsIndexing(filePath: String, contentHash: String) -> Bool {
        filesByPath[filePath]?.contentHash != contentHash
    }

    public func upsert(_ snapshot: FileIndexSnapshot) {
        if let existing = filesByPath[snapshot.filePath] {
            if existing.contentHash == snapshot.contentHash {
                touch(snapshot.filePath)
                return
            }
            removeFromInvertedIndexes(existing)
            accessOrder.removeAll { $0 == snapshot.filePath }
        }
        filesByPath[snapshot.filePath] = snapshot
        if snapshot.language == .python { pythonPaths.insert(snapshot.filePath) }
        addToInvertedIndexes(snapshot)
        accessOrder.append(snapshot.filePath)
        evictIfNeeded()
    }

    public func removeFile(at path: String) {
        guard let existing = filesByPath.removeValue(forKey: path) else { return }
        pythonPaths.remove(path)
        removeFromInvertedIndexes(existing)
        accessOrder.removeAll { $0 == path }
    }

    /// Reconciles the index against the current workspace file list, removing deleted entries.
    public func retainOnly(paths validPaths: Set<String>) {
        let stale = filesByPath.keys.filter { !validPaths.contains($0) }
        for path in stale {
            removeFile(at: path)
        }
    }

    public func searchSymbols(query: String, limit: Int = 50) -> [SymbolDeclaration] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let lower = trimmed.lowercased()

        var exact: [SymbolDeclaration] = []
        var prefix: [SymbolDeclaration] = []
        var contains: [SymbolDeclaration] = []

        for name in declarationsByName.names {
            let nameLower = name.lowercased()
            guard nameLower.contains(lower) else { continue }
            let declarations = declarationsByName[name] ?? []
            if nameLower == lower {
                exact.append(contentsOf: declarations)
            } else if nameLower.hasPrefix(lower) {
                prefix.append(contentsOf: declarations)
            } else {
                contains.append(contentsOf: declarations)
            }
        }

        let ordered = (exact.sorted(by: symbolOrder)
            + prefix.sorted(by: symbolOrder)
            + contains.sorted(by: symbolOrder))
        return Array(ordered.prefix(limit))
    }

    public func fileOutline(for filePath: String) -> [OutlineNode] {
        guard let snapshot = filesByPath[filePath] else { return [] }
        let sorted = snapshot.declarations.sorted { $0.range.offset < $1.range.offset }
        var childrenByParent: [String: [SymbolDeclaration]] = [:]
        var roots: [SymbolDeclaration] = []

        // Bind each member to its nearest preceding parent declaration. An
        // extension or overload may share a name, but never its source identity.
        var latestByName: [String: String] = [:]
        for decl in sorted {
            if let parent = decl.enclosingSymbol, let id = latestByName[parent] {
                childrenByParent[id, default: []].append(decl)
            } else {
                roots.append(decl)
            }
            latestByName[decl.qualifiedName] = decl.id
        }

        var nodes: [String: OutlineNode] = [:]
        for decl in sorted.reversed() {
            let children = (childrenByParent[decl.id] ?? []).compactMap { nodes[$0.id] }
            nodes[decl.id] = OutlineNode(declaration: decl, children: children)
        }
        return roots.compactMap { nodes[$0.id] }
    }

    public func reference(at utf16Offset: Int, in filePath: String) -> SymbolReference? {
        guard let snapshot = filesByPath[filePath] else { return nil }
        return snapshot.references
            .filter { $0.range.contains(utf16Offset: utf16Offset) }
            .min { $0.range.length < $1.range.length }
    }

    private func javaMatches(_ ref: SymbolReference, in file: FileIndexSnapshot) -> [SymbolDeclaration] {
        guard let java = file.java else { return [] }
        let offset = ref.range.offset
        let owners = file.declarations.filter {
            $0.range.offset <= offset && offset < (java.scopeEnds[$0.range.offset] ?? 0)
                && [.class, .struct, .enum, .protocol].contains($0.kind)
        }.reversed()
        func local(_ name: String) -> SymbolDeclaration? {
            file.declarations.last {
                $0.name == name && $0.kind == .variable && $0.range.offset <= offset
                    && offset < (java.scopeEnds[$0.range.offset] ?? 0)
            }
        }
        func visible(_ decl: SymbolDeclaration) -> Bool {
            guard decl.language == .java else { return false }
            if decl.filePath == file.filePath { return true }
            guard visibility.allows(decl.filePath, from: file.filePath) else { return false }
            if decl.modifiers.contains("private") { return false }
            if file.filePath.contains("/main/") && decl.filePath.contains("/test/") { return false }
            return decl.modifiers.contains("public") || filesByPath[decl.filePath]?.java?.package == java.package
                || (decl.enclosingSymbol != nil && (declarationsByName[decl.enclosingSymbol!.split(separator: ".").last.map(String.init) ?? ""] ?? [])
                    .contains { $0.kind == .protocol && $0.qualifiedName == decl.enclosingSymbol })
        }
        func types(_ name: String) -> [SymbolDeclaration] {
            let list = (declarationsByName[name] ?? []).filter {
                [.class, .struct, .enum, .protocol].contains($0.kind) && visible($0)
            }
            let explicit = file.imports.filter { $0.hasSuffix("." + name) }
            if !explicit.isEmpty { return list.filter { explicit.contains($0.qualifiedName) } }
            let same = list.filter { $0.qualifiedName == (java.package.isEmpty ? name : java.package + "." + name) }
            if !same.isEmpty { return same }
            return list.filter {
                $0.qualifiedName == "java.lang." + name || file.imports.contains(String($0.qualifiedName.dropLast(name.count)) + "*")
                    || owners.map(\.qualifiedName).contains($0.enclosingSymbol ?? "")
            }
        }
        let candidates = (declarationsByName[ref.name] ?? []).filter(visible)
        if ref.kind == .importModule {
            return candidates.filter { $0.qualifiedName == (ref.qualifier ?? "") + "." + ref.name }
        }
        if ref.qualifier == nil, let variable = local(ref.name) { return [variable] }
        var receivers = Array(owners)
        if let q = ref.qualifier, q != "this" {
            if q == "super" {
                receivers = (owners.first?.conformances ?? []).flatMap(types)
            } else {
                let binding = local(q) ?? file.declarations.first {
                    $0.kind == .property && $0.name == q && owners.map(\.qualifiedName).contains($0.enclosingSymbol ?? "")
                }
                receivers = types(binding.flatMap { java.types[$0.range.offset] } ?? q)
            }
        }
        var visited = Set<String>()
        while !receivers.isEmpty {
            let names = Set(receivers.map(\.qualifiedName)).subtracting(visited)
            if names.isEmpty { break }
            visited.formUnion(names)
            let members = candidates.filter { decl in
                guard names.contains(decl.enclosingSymbol ?? ""), decl.kind != .initializer else { return false }
                if ref.kind == .call {
                    guard decl.kind == .method else { return false }
                    if let n = java.arity[offset], let m = filesByPath[decl.filePath]?.java?.arity[decl.range.offset] { return n == m }
                }
                return true
            }
            if !members.isEmpty { return members }
            receivers = receivers.filter { names.contains($0.qualifiedName) }.flatMap { $0.conformances.flatMap(types) }
        }
        guard ref.qualifier == nil else { return [] }
        let imported = candidates.filter { d in
            guard let owner = d.enclosingSymbol, d.modifiers.contains("static") else { return false }
            return file.imports.contains(owner + "." + d.name) || file.imports.contains(owner + ".*")
        }
        return imported.isEmpty ? types(ref.name) : imported
    }

    public func findReferences(to declaration: SymbolDeclaration) -> [NavigationTarget] {
        if declaration.language == .python { return pythonReferences(to: declaration) }
        return findReferences(named: declaration.name).filter { target in
            guard let file = filesByPath[target.filePath] else { return false }
            if declaration.language != .java { return file.language != .java }
            guard let ref = reference(at: target.offset, in: target.filePath), ref.kind != .resourceLiteral else { return false }
            return javaMatches(ref, in: file).contains { $0.id == declaration.id }
        }
    }

    public func resolveDefinition(
        symbolName: String,
        fromFile filePath: String? = nil,
        enclosingSymbol: String? = nil,
        qualifier: String? = nil,
        offset: Int? = nil
    ) -> NavigationOutcome {
        if let filePath, let file = filesByPath[filePath], file.language == .java {
            let ref = offset.flatMap { reference(at: $0, in: filePath) }
                ?? file.references.first { $0.name == symbolName && $0.qualifier == qualifier && $0.enclosingSymbol == enclosingSymbol }
                ?? SymbolReference(name: symbolName, filePath: filePath, range: SourceRange(offset: offset ?? 0, length: 0, line: 1, column: 1),
                                   enclosingSymbol: enclosingSymbol, qualifier: qualifier)
            let matches = javaMatches(ref, in: file)
            if matches.count == 1 { return .resolved(target(for: matches[0])) }
            if matches.isEmpty { return .unresolved(reason: "No visible Java declaration for '\(symbolName)' in this scope. Check imports and available dependency sources.") }
            return .ambiguous(matches.sorted(by: symbolOrder).map { target(for: $0) }, reason: "Several Java declarations match this reference.")
        }
        let candidates = (declarationsByName[symbolName] ?? []).filter { filePath == nil || $0.language != .java }
        guard !candidates.isEmpty else {
            return .unresolved(reason: "No declaration for '\(symbolName)' was found in the indexed workspace.")
        }

        if let qualifier, !qualifier.isEmpty {
            let qualifiedMatches = candidates.filter {
                $0.enclosingSymbol == qualifier
                    || $0.enclosingSymbol?.hasSuffix(".\(qualifier)") == true
                    || $0.qualifiedName == "\(qualifier).\(symbolName)"
            }
            if qualifiedMatches.count == 1 {
                return .resolved(target(for: qualifiedMatches[0]))
            }
            if qualifiedMatches.count > 1 {
                return .ambiguous(
                    qualifiedMatches.sorted(by: symbolOrder).map { target(for: $0) },
                    reason: "Multiple declarations match '\(qualifier).\(symbolName)'."
                )
            }
        }

        // Prefer a member in the exact same enclosing type/scope when unambiguous.
        if let enclosingSymbol {
            let scoped = candidates.filter { $0.enclosingSymbol == enclosingSymbol }
            if scoped.count == 1 {
                return .resolved(target(for: scoped[0]))
            }
            if scoped.count > 1 {
                return .ambiguous(
                    scoped.sorted(by: symbolOrder).map { target(for: $0) },
                    reason: "Multiple declarations of '\(symbolName)' exist in '\(enclosingSymbol)'."
                )
            }
        }

        if candidates.count == 1 {
            return .resolved(target(for: candidates[0]))
        }

        return .ambiguous(
            candidates.sorted(by: symbolOrder).map { target(for: $0) },
            reason: "Found \(candidates.count) declarations named '\(symbolName)'."
        )
    }

    /// Directories that are import roots for Python modules, relative to the workspace root.
    public func setPythonImportRoots(_ roots: [String]) {
        pythonRoots = roots.isEmpty ? [""] : roots
    }

    /// Library trees (standard library, dependencies) load files lazily. In that mode a path-suffix match
    /// could pick the wrong module, so it is off, and a module that is not loaded yet is reported as
    /// `external` so the loader knows what to fetch.
    public func setPythonLibraryMode(_ enabled: Bool) {
        pythonSuffixMatch = !enabled
        pythonLoadHints = enabled
    }

    /// Resolves a dotted name against only the files in this index. See `PythonResolver.resolveDotted`.
    public func resolvePythonDotted(_ dotted: String) -> ReferenceResolution {
        pythonResolver().resolveDotted(dotted)
    }

    func pythonResolver() -> PythonResolver {
        PythonResolver(
            files: filesByPath, pythonPaths: pythonPaths, roots: pythonRoots, allowsSuffixMatch: pythonSuffixMatch,
            emitsLoadHints: pythonLoadHints
        )
    }

    /// Resolves a `module:attribute` entry point named in a manifest to its function or class.
    public func resolvePythonEntryPoint(_ entry: PythonEntryPoint, manifest: String) -> ReferenceResolution {
        pythonResolver().resolveObject(module: entry.module, attribute: entry.attribute, from: manifest)
    }

    /// Resolves the reference at `utf16Offset`. Python goes through import- and scope-aware resolution.
    /// Other languages use the name-based resolver.
    public func resolveReference(at utf16Offset: Int, in filePath: String) -> ReferenceResolution? {
        guard let snapshot = filesByPath[filePath], let reference = reference(at: utf16Offset, in: filePath) else { return nil }
        return resolve(reference, in: snapshot, offset: utf16Offset)
    }

    private func resolve(_ reference: SymbolReference, in snapshot: FileIndexSnapshot, offset: Int? = nil) -> ReferenceResolution {
        if snapshot.language == .python {
            return pythonResolver().resolve(reference, in: snapshot)
        }
        return ReferenceResolution(outcome: resolveDefinition(
            symbolName: reference.name, fromFile: snapshot.filePath,
            enclosingSymbol: reference.enclosingSymbol, qualifier: reference.qualifier, offset: offset
        ))
    }

    /// References that resolve to `declaration`. For Python this is exact: a same-named member of another
    /// class, or a local variable that shadows the name, is not a reference to it.
    private func pythonReferences(to declaration: SymbolDeclaration) -> [NavigationTarget] {
        let resolver = pythonResolver()
        var matches: [SymbolReference] = []
        for ref in referencesByName[declaration.name] ?? [] {
            guard let snapshot = filesByPath[ref.filePath], snapshot.language == .python else { continue }
            let resolution = resolver.resolve(ref, in: snapshot)
            let hit: Bool
            switch resolution.outcome {
            case .resolved(let target): hit = target.id == declaration.id
            case .ambiguous(let targets, _): hit = targets.contains { $0.id == declaration.id }
            case .unresolved: hit = false
            }
            if hit { matches.append(ref) }
        }
        return referenceTargets(matches)
    }

    private func pythonTypeHierarchy(for declaration: SymbolDeclaration) -> TypeHierarchy {
        let resolver = pythonResolver()
        let supertypes = resolver.linearize(declaration).classes.dropFirst().map { resolver.target(for: $0) }
        var subtypes: [SymbolDeclaration] = []
        for candidate in conformersByTypeName[declaration.name] ?? [] where candidate.language == .python && candidate.id != declaration.id {
            // `conformersByTypeName` is keyed by a base's last name component. Confirm the base resolves here.
            let ancestors = resolver.linearize(candidate).classes.dropFirst()
            if ancestors.contains(where: { $0.id == declaration.id }) { subtypes.append(candidate) }
        }
        return TypeHierarchy(
            symbol: declaration,
            supertypes: Array(supertypes),
            subtypes: subtypes.sorted(by: symbolOrder).map { resolver.target(for: $0) }
        )
    }

    private func pythonCallHierarchy(for declaration: SymbolDeclaration) -> CallHierarchy {
        let resolver = pythonResolver()
        // A call to a class constructs it, so the class's `__init__` is what runs.
        func calledDeclarations(_ ref: SymbolReference, in snapshot: FileIndexSnapshot) -> [SymbolDeclaration] {
            let resolution = resolver.resolve(ref, in: snapshot)
            // Only an established destination makes a call edge. A list of possible matches does not.
            guard case .resolved(let resolvedTarget) = resolution.outcome else { return [] }
            return [resolvedTarget.id].compactMap { id in
                guard let declaration = filesByPath.values.lazy.compactMap({ $0.declarations.first { $0.id == id } }).first
                else { return nil }
                if [.class, .struct, .enum].contains(declaration.kind),
                   let initializer = filesByPath[declaration.filePath]?.declarations.first(where: {
                       $0.kind == .initializer && $0.enclosingSymbol == declaration.qualifiedName
                   }) { return initializer }
                return declaration
            }
        }

        var callers: [SymbolReference] = []
        let names = Set([declaration.name] + (declaration.kind == .initializer
            ? [declaration.enclosingSymbol.map { String($0.split(separator: ".").last ?? "") } ?? ""] : []))
        for name in names {
            for ref in referencesByName[name] ?? [] where ref.kind == .call {
                guard let snapshot = filesByPath[ref.filePath], snapshot.language == .python else { continue }
                if calledDeclarations(ref, in: snapshot).contains(where: { $0.id == declaration.id }) { callers.append(ref) }
            }
        }
        let callerTargets = callers
            .sorted { $0.filePath == $1.filePath ? $0.range.offset < $1.range.offset : $0.filePath < $1.filePath }
            .map { ref in
                NavigationTarget(
                    id: "caller:\(ref.filePath):\(ref.range.offset):\(ref.name)",
                    title: ref.enclosingSymbol ?? ref.filePath, subtitle: "\(ref.filePath):\(ref.range.line)",
                    filePath: ref.filePath, offset: ref.range.offset, line: ref.range.line,
                    symbolKind: .function, destinationKind: .workspaceSource
                )
            }

        var callees: [NavigationTarget] = []
        if let snapshot = filesByPath[declaration.filePath] {
            var seen = Set<String>()
            for call in snapshot.references where call.kind == .call && call.enclosingSymbol == declaration.qualifiedName {
                let resolved = calledDeclarations(call, in: snapshot)
                guard resolved.count == 1, let callee = resolved.first, seen.insert(callee.id).inserted else { continue }
                callees.append(resolver.target(for: callee))
            }
        }
        return CallHierarchy(symbol: declaration, callers: callerTargets, callees: callees)
    }

    private func referenceTargets(_ refs: [SymbolReference]) -> [NavigationTarget] {
        refs.sorted {
            if $0.filePath != $1.filePath {
                return $0.filePath.localizedStandardCompare($1.filePath) == .orderedAscending
            }
            return $0.range.offset < $1.range.offset
        }.map { ref in
            let context = ref.enclosingSymbol.map { "\($0) · \(ref.filePath):\(ref.range.line)" }
                ?? "\(ref.filePath):\(ref.range.line)"
            return NavigationTarget(
                id: "ref:\(ref.filePath):\(ref.range.offset):\(ref.name)", title: ref.name, subtitle: context,
                filePath: ref.filePath, offset: ref.range.offset, line: ref.range.line,
                symbolKind: .other, destinationKind: .workspaceSource
            )
        }
    }

    public func findReferences(named symbolName: String) -> [NavigationTarget] {
        guard let refs = referencesByName[symbolName] else { return [] }
        return refs.sorted {
            if $0.filePath != $1.filePath {
                return $0.filePath.localizedStandardCompare($1.filePath) == .orderedAscending
            }
            return $0.range.offset < $1.range.offset
        }.map { ref in
            let context = ref.enclosingSymbol.map { "\($0) · \(ref.filePath):\(ref.range.line)" }
                ?? "\(ref.filePath):\(ref.range.line)"
            return NavigationTarget(
                id: "ref:\(ref.filePath):\(ref.range.offset):\(ref.name)",
                title: ref.name,
                subtitle: context,
                filePath: ref.filePath,
                offset: ref.range.offset,
                line: ref.range.line,
                symbolKind: .other,
                destinationKind: .workspaceSource
            )
        }
    }

    public func typeHierarchy(for declaration: SymbolDeclaration) -> TypeHierarchy {
        if declaration.language == .python { return pythonTypeHierarchy(for: declaration) }
        func inherits(_ type: SymbolDeclaration, _ base: SymbolDeclaration) -> Bool {
            guard type.language == .java else { return base.language != .java }
            guard let file = filesByPath[type.filePath] else { return false }
            let ref = SymbolReference(name: base.name, filePath: type.filePath, range: type.range)
            return javaMatches(ref, in: file).contains { $0.id == base.id }
        }
        let supertypes = declaration.conformances.flatMap { name -> [NavigationTarget] in
            let baseName = baseTypeName(name)
            return (declarationsByName[baseName] ?? []).filter { inherits(declaration, $0) }.sorted(by: symbolOrder).map { target(for: $0) }
        }
        let subtypes = (conformersByTypeName[declaration.name] ?? [])
            .filter { $0.id != declaration.id && inherits($0, declaration) }
            .sorted(by: symbolOrder)
            .map { target(for: $0) }
        return TypeHierarchy(symbol: declaration, supertypes: supertypes, subtypes: subtypes)
    }

    private func callable(for call: SymbolReference) -> SymbolDeclaration? {
        guard call.kind == .call else { return nil }
        if let file = filesByPath[call.filePath], file.language == .java {
            let matches = javaMatches(call, in: file)
            return matches.count == 1 ? matches.first : nil
        }
        let matches = (declarationsByName[call.name] ?? []).filter { decl in
            guard decl.language != .java else { return false }
            switch decl.kind {
            case .function, .method, .initializer, .struct, .class, .actor, .enum, .enumCase, .macro:
                guard let qualifier = call.qualifier else { return true }
                return decl.enclosingSymbol?.split(separator: ".").last.map(String.init) == qualifier
            default:
                return false
            }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    public func callHierarchy(for declaration: SymbolDeclaration) -> CallHierarchy {
        if declaration.language == .python { return pythonCallHierarchy(for: declaration) }
        let callers = (referencesByName[declaration.name] ?? [])
            .filter { callable(for: $0)?.id == declaration.id }
            .sorted { $0.filePath == $1.filePath ? $0.range.offset < $1.range.offset : $0.filePath < $1.filePath }
            .map { ref in
                NavigationTarget(
                    id: "caller:\(ref.filePath):\(ref.range.offset):\(ref.name)",
                    title: ref.enclosingSymbol ?? ref.filePath,
                    subtitle: "\(ref.filePath):\(ref.range.line)",
                    filePath: ref.filePath,
                    offset: ref.range.offset,
                    line: ref.range.line,
                    symbolKind: .function,
                    destinationKind: .workspaceSource
                )
            }

        var callees: [NavigationTarget] = []
        if let snapshot = filesByPath[declaration.filePath] {
            let callsInScope = snapshot.references.filter {
                $0.kind == .call && $0.enclosingSymbol == declaration.qualifiedName
            }
            var seen: Set<String> = []
            for call in callsInScope {
                if let decl = callable(for: call), seen.insert(decl.id).inserted {
                    callees.append(target(for: decl))
                }
            }
        }

        return CallHierarchy(symbol: declaration, callers: callers, callees: callees)
    }

    /// Saves atomically so a failed write leaves any previously persisted index intact. Encoding and
    /// compression of a large index take seconds, so they run off the actor and taps and searches keep
    /// being answered while the index is written.
    public func save(to url: URL, workspaceKey: String, revision: String) async throws {
        let payload = PersistedWorkspaceIndex(
            workspaceKey: workspaceKey,
            revision: revision,
            files: filesByPath.values.sorted { $0.filePath < $1.filePath }
        )
        try await Task.detached(priority: .utility) { try Self.write(payload, to: url) }.value
    }

    private static func write(_ payload: PersistedWorkspaceIndex, to url: URL) throws {
        let data = try (JSONEncoder().encode(payload) as NSData).compressed(using: .lzfse) as Data
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Loads a persisted index only if the schema version and revision match; otherwise leaves current state untouched.
    @discardableResult
    public func load(from url: URL, expectedWorkspaceKey: String, expectedRevision: String) -> Bool {
        guard let compressed = try? Data(contentsOf: url),
              let data = try? (compressed as NSData).decompressed(using: .lzfse) as Data,
              let payload = try? JSONDecoder().decode(PersistedWorkspaceIndex.self, from: data),
              payload.schemaVersion == PersistedWorkspaceIndex.currentSchemaVersion,
              payload.workspaceKey == expectedWorkspaceKey,
              payload.revision == expectedRevision else {
            return false
        }
        filesByPath.removeAll()
        accessOrder.removeAll()
        declarationsByName.removeAll()
        referencesByName.removeAll()
        conformersByTypeName.removeAll()
        pythonPaths.removeAll()
        for snapshot in payload.files {
            upsert(snapshot)
        }
        return true
    }

    private func target(for declaration: SymbolDeclaration) -> NavigationTarget {
        if declaration.language == .java && declaration.filePath.hasPrefix("/") {
            return NavigationTarget(declaration: declaration, destinationKind: .dependencySource)
        }
        let kind: DestinationKind = declaration.filePath.hasSuffix(".swiftinterface") ? .interface : .workspaceSource
        return NavigationTarget(declaration: declaration, destinationKind: kind)
    }

    private func symbolOrder(_ a: SymbolDeclaration, _ b: SymbolDeclaration) -> Bool {
        if a.filePath != b.filePath {
            return a.filePath.localizedStandardCompare(b.filePath) == .orderedAscending
        }
        return a.range.offset < b.range.offset
    }

    private func addToInvertedIndexes(_ snapshot: FileIndexSnapshot) {
        let file = snapshot.filePath
        for decl in snapshot.declarations {
            declarationsByName.insert(decl, name: decl.name, file: file)
            for conformance in decl.conformances {
                conformersByTypeName.insert(decl, name: baseTypeName(conformance), file: file)
            }
        }
        for ref in snapshot.references {
            referencesByName.insert(ref, name: ref.name, file: file)
        }
    }

    private func removeFromInvertedIndexes(_ snapshot: FileIndexSnapshot) {
        let file = snapshot.filePath
        declarationsByName.remove(file: file, names: snapshot.declarations.map(\.name))
        conformersByTypeName.remove(
            file: file, names: snapshot.declarations.flatMap { $0.conformances.map(baseTypeName) }
        )
        referencesByName.remove(file: file, names: snapshot.references.map(\.name))
    }

    private func baseTypeName(_ name: String) -> String {
        let withoutGenerics = name.split(separator: "<", maxSplits: 1).first.map(String.init) ?? name
        return withoutGenerics.split(separator: ".").last.map(String.init) ?? withoutGenerics
    }

    private func touch(_ path: String) {
        if accessOrder.last != path {
            accessOrder.removeAll { $0 == path }
            accessOrder.append(path)
        }
    }

    private func evictIfNeeded() {
        while filesByPath.count > maxCachedFiles, let oldest = accessOrder.first {
            removeFile(at: oldest)
        }
    }
}
