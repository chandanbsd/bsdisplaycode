import Foundation

public enum DestinationKind: String, Hashable, Codable, Sendable {
    case workspaceSource
    case dependencySource
    case interface
    case documentation
    case resource
}

/// A place the reader can open.
public struct NavigationTarget: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let filePath: String
    public let offset: Int
    public let line: Int
    public let symbolKind: SymbolKind
    public let destinationKind: DestinationKind

    public init(
        id: String? = nil,
        title: String,
        subtitle: String,
        filePath: String,
        offset: Int,
        line: Int,
        symbolKind: SymbolKind,
        destinationKind: DestinationKind = .workspaceSource
    ) {
        self.id = id ?? "\(filePath):\(offset):\(title)"
        self.title = title
        self.subtitle = subtitle
        self.filePath = filePath
        self.offset = offset
        self.line = line
        self.symbolKind = symbolKind
        self.destinationKind = destinationKind
    }
}

extension NavigationTarget {
    public init(declaration: SymbolDeclaration) {
        self.init(
            id: declaration.id, title: declaration.name,
            subtitle: Self.location(declaration.filePath, declaration.range, in: declaration.enclosingSymbol),
            filePath: declaration.filePath, offset: declaration.range.offset, line: declaration.range.line,
            symbolKind: declaration.kind, destinationKind: .source(at: declaration.filePath)
        )
    }

    /// The place a name is used.
    init(reference: SymbolReference) {
        self.init(
            id: "ref:\(reference.filePath):\(reference.range.offset):\(reference.name)", title: reference.name,
            subtitle: Self.location(reference.filePath, reference.range, in: reference.enclosingSymbol),
            filePath: reference.filePath, offset: reference.range.offset, line: reference.range.line,
            symbolKind: .other
        )
    }

    /// The function a call is made from, opened at the call.
    init(caller call: SymbolReference) {
        self.init(
            id: "caller:\(call.filePath):\(call.range.offset):\(call.name)", title: call.enclosingSymbol ?? call.filePath,
            subtitle: Self.location(call.filePath, call.range), filePath: call.filePath, offset: call.range.offset,
            line: call.range.line, symbolKind: .function
        )
    }

    private static func location(_ path: String, _ range: SourceRange, in owner: String? = nil) -> String {
        [owner, "\(path):\(range.line)"].compactMap { $0 }.joined(separator: " · ")
    }
}

extension DestinationKind {
    /// Workspace files have relative paths. An absolute path is a downloaded library.
    static func source(at path: String) -> DestinationKind {
        if path.hasPrefix("/") { return .dependencySource }
        return path.hasSuffix(".swiftinterface") || path.hasSuffix(".pyi") ? .interface : .workspaceSource
    }
}

/// Three-way navigation contract matching baseline/desired-state/00005-multilanguage-project-support.md.
public enum NavigationOutcome: Hashable, Sendable {
    case resolved(NavigationTarget)
    case ambiguous([NavigationTarget], reason: String)
    case unresolved(reason: String)

    /// The destinations on offer: one, several or none.
    public var targets: [NavigationTarget] {
        switch self {
        case .resolved(let target): [target]
        case .ambiguous(let targets, _): targets
        case .unresolved: []
        }
    }
}

/// A symbol that lives outside the workspace, named by its dotted path, such as `os.path.join` or
/// `django.db.models.Model.objects`.
public struct ExternalSymbolReference: Hashable, Codable, Sendable {
    public let language: LanguageID
    public let dotted: String

    public init(language: LanguageID, dotted: String) {
        self.language = language
        self.dotted = dotted
    }
}

/// What one reference leads to. `external` is set when the name leaves the workspace, so library source can be
/// looked up for it.
public struct ReferenceResolution: Hashable, Sendable {
    public let outcome: NavigationOutcome
    public let external: ExternalSymbolReference?

    public init(outcome: NavigationOutcome, external: ExternalSymbolReference? = nil) {
        self.outcome = outcome
        self.external = external
    }

    /// One declaration is the destination. Several are candidates, explained by `ambiguity`.
    init(_ declarations: [SymbolDeclaration], ambiguity: String) {
        let targets = declarations.sorted(by: SymbolDeclaration.isOrderedBefore).map { NavigationTarget(declaration: $0) }
        self.init(outcome: targets.count == 1 ? .resolved(targets[0]) : .ambiguous(targets, reason: ambiguity))
    }

    static func unresolved(_ reason: String) -> ReferenceResolution {
        ReferenceResolution(outcome: .unresolved(reason: reason))
    }
}

public struct TypeHierarchy: Hashable, Sendable {
    public let symbol: SymbolDeclaration
    public let supertypes: [NavigationTarget]
    public let subtypes: [NavigationTarget]

    public init(symbol: SymbolDeclaration, supertypes: [NavigationTarget], subtypes: [NavigationTarget]) {
        self.symbol = symbol
        self.supertypes = supertypes
        self.subtypes = subtypes
    }
}

public struct CallHierarchy: Hashable, Sendable {
    public let symbol: SymbolDeclaration
    public let callers: [NavigationTarget]
    public let callees: [NavigationTarget]

    public init(symbol: SymbolDeclaration, callers: [NavigationTarget], callees: [NavigationTarget]) {
        self.symbol = symbol
        self.callers = callers
        self.callees = callees
    }
}
