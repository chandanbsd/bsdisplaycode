import CryptoKit
import Foundation

/// Persisted snapshot envelope stored on disk per workspace revision.
public struct PersistedWorkspaceIndex: Codable, Sendable {
    public static let currentSchemaVersion = 2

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

/// Incremental, bounded-memory workspace index shared across all language providers.
/// Never guesses on ambiguous references: returns `.ambiguous` or `.unresolved` with context.
public actor WorkspaceIndex {
    private var filesByPath: [String: FileIndexSnapshot] = [:]
    private var accessOrder: [String] = []
    private var declarationsByName: [String: [SymbolDeclaration]] = [:]
    private var referencesByName: [String: [SymbolReference]] = [:]
    private var conformersByTypeName: [String: [SymbolDeclaration]] = [:]

    public let maxCachedFiles: Int

    public init(maxCachedFiles: Int = 5_000) {
        self.maxCachedFiles = max(1, maxCachedFiles)
    }

    public static func contentHash(of source: String) -> String {
        let digest = SHA256.hash(data: Data(source.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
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
        addToInvertedIndexes(snapshot)
        accessOrder.append(snapshot.filePath)
        evictIfNeeded()
    }

    public func removeFile(at path: String) {
        guard let existing = filesByPath.removeValue(forKey: path) else { return }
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

        for (name, declarations) in declarationsByName {
            let nameLower = name.lowercased()
            if nameLower == lower {
                exact.append(contentsOf: declarations)
            } else if nameLower.hasPrefix(lower) {
                prefix.append(contentsOf: declarations)
            } else if nameLower.contains(lower) {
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

    public func resolveDefinition(
        symbolName: String,
        fromFile filePath: String? = nil,
        enclosingSymbol: String? = nil,
        qualifier: String? = nil
    ) -> NavigationOutcome {
        guard let candidates = declarationsByName[symbolName], !candidates.isEmpty else {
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
        let supertypes = declaration.conformances.flatMap { name -> [NavigationTarget] in
            let baseName = baseTypeName(name)
            return (declarationsByName[baseName] ?? []).sorted(by: symbolOrder).map { target(for: $0) }
        }
        let subtypes = (conformersByTypeName[declaration.name] ?? [])
            .filter { $0.id != declaration.id }
            .sorted(by: symbolOrder)
            .map { target(for: $0) }
        return TypeHierarchy(symbol: declaration, supertypes: supertypes, subtypes: subtypes)
    }

    private func callable(for call: SymbolReference) -> SymbolDeclaration? {
        guard call.kind == .call else { return nil }
        let matches = (declarationsByName[call.name] ?? []).filter { decl in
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

    /// Saves atomically so a failed write leaves any previously persisted index intact.
    public func save(to url: URL, workspaceKey: String, revision: String) throws {
        let payload = PersistedWorkspaceIndex(
            workspaceKey: workspaceKey,
            revision: revision,
            files: filesByPath.values.sorted { $0.filePath < $1.filePath }
        )
        let data = try JSONEncoder().encode(payload)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Loads a persisted index only if the schema version and revision match; otherwise leaves current state untouched.
    @discardableResult
    public func load(from url: URL, expectedWorkspaceKey: String, expectedRevision: String) -> Bool {
        guard let data = try? Data(contentsOf: url),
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
        for snapshot in payload.files {
            upsert(snapshot)
        }
        return true
    }

    private func target(for declaration: SymbolDeclaration) -> NavigationTarget {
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
        for decl in snapshot.declarations {
            declarationsByName[decl.name, default: []].append(decl)
            for conformance in decl.conformances {
                conformersByTypeName[baseTypeName(conformance), default: []].append(decl)
            }
        }
        for ref in snapshot.references {
            referencesByName[ref.name, default: []].append(ref)
        }
    }

    private func removeFromInvertedIndexes(_ snapshot: FileIndexSnapshot) {
        let removedIDs = Set(snapshot.declarations.map(\.id))
        for decl in snapshot.declarations {
            if var list = declarationsByName[decl.name] {
                list.removeAll { removedIDs.contains($0.id) }
                declarationsByName[decl.name] = list.isEmpty ? nil : list
            }
            for conformance in decl.conformances {
                let base = baseTypeName(conformance)
                if var list = conformersByTypeName[base] {
                    list.removeAll { removedIDs.contains($0.id) }
                    conformersByTypeName[base] = list.isEmpty ? nil : list
                }
            }
        }
        for ref in snapshot.references {
            if var list = referencesByName[ref.name] {
                list.removeAll { $0.filePath == snapshot.filePath }
                referencesByName[ref.name] = list.isEmpty ? nil : list
            }
        }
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
