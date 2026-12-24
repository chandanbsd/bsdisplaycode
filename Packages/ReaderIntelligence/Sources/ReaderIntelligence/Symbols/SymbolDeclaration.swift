import Foundation

public enum SymbolKind: String, Hashable, Codable, Sendable, CaseIterable {
    case module
    case `class`
    case `struct`
    case `enum`
    case `protocol`
    case `actor`
    case `extension`
    case function
    case method
    case initializer
    case property
    case variable
    case typeAlias
    case enumCase
    case macro
    case resource
    case route
    case view
    case other

    /// Whether the symbol declares a type that can have members.
    public var isType: Bool {
        switch self {
        case .class, .struct, .enum, .protocol, .actor: true
        default: false
        }
    }

    /// Whether a call can run or construct the symbol.
    var isCallable: Bool {
        switch self {
        case .function, .method, .initializer, .struct, .class, .actor, .enum, .enumCase, .macro: true
        default: false
        }
    }

    public var systemImageName: String {
        switch self {
        case .module: "shippingbox"
        case .class: "c.square"
        case .struct: "s.square"
        case .enum: "e.square"
        case .protocol: "p.square"
        case .actor: "a.square"
        case .extension: "plus.square"
        case .function, .method, .initializer: "f.cursive"
        case .property, .variable: "v.square"
        case .typeAlias: "t.square"
        case .enumCase: "list.bullet"
        case .macro: "number.square"
        case .resource: "photo"
        case .route: "arrow.triangle.branch"
        case .view: "rectangle.3.group"
        case .other: "circle.fill"
        }
    }
}

public struct SymbolDeclaration: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let qualifiedName: String
    public let kind: SymbolKind
    public let language: LanguageID
    public let filePath: String
    public let range: SourceRange
    public let enclosingSymbol: String?
    public let signature: String?
    public let documentation: String?
    public let conformances: [String]
    public let modifiers: [String]

    public init(
        id: String? = nil,
        name: String,
        qualifiedName: String? = nil,
        kind: SymbolKind,
        language: LanguageID,
        filePath: String,
        range: SourceRange,
        enclosingSymbol: String? = nil,
        signature: String? = nil,
        documentation: String? = nil,
        conformances: [String] = [],
        modifiers: [String] = []
    ) {
        self.name = name
        let resolvedQualified = qualifiedName ?? enclosingSymbol.map { "\($0).\(name)" } ?? name
        self.qualifiedName = resolvedQualified
        self.id = id ?? "\(filePath):\(range.offset):\(kind.rawValue):\(resolvedQualified)"
        self.kind = kind
        self.language = language
        self.filePath = filePath
        self.range = range
        self.enclosingSymbol = enclosingSymbol
        self.signature = signature
        self.documentation = documentation
        self.conformances = conformances
        self.modifiers = modifiers
    }
}

extension SymbolDeclaration {
    /// What tells the symbol from others in a list. Several methods can share a route's path, and a Rust type can have
    /// many `impl` blocks, so those are shown whole: `GET /orders → list` and `impl Display for Order`.
    public var listTitle: String {
        // An Elixir module is known by its full name, and a function by how many arguments it takes.
        if language == .elixir, kind == .module || kind == .protocol { return qualifiedName }
        if language == .elixir, kind == .function || kind == .macro || kind == .method, let slash = qualifiedName.lastIndex(of: "/"),
           Int(qualifiedName[qualifiedName.index(after: slash)...]) != nil { return name + qualifiedName[slash...] }
        let isShownWhole = kind == .route || (kind == .extension && [.rust, .elixir].contains(language))
        return isShownWhole ? signature ?? qualifiedName : name
    }

    /// Marks a C-family prototype or forward declaration, which promises a definition that is elsewhere.
    static let forwardModifier = "forward"

    /// Whether this is where the symbol is defined. An extension and a forward declaration only refer to a
    /// definition.
    var isDefinition: Bool { kind != .extension && !modifiers.contains(Self.forwardModifier) }

    /// By file, in the order people sort file names, and then by position.
    static func isOrderedBefore(_ first: SymbolDeclaration, _ second: SymbolDeclaration) -> Bool {
        first.filePath == second.filePath
            ? first.range.offset < second.range.offset
            : first.filePath.localizedStandardCompare(second.filePath) == .orderedAscending
    }
}
