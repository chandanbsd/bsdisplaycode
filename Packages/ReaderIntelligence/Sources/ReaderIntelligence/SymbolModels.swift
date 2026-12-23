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

/// UTF-16 offset/length range matching `NSString` and `UITextView`, plus 1-based line/column.
public struct SourceRange: Hashable, Codable, Sendable {
    public let offset: Int
    public let length: Int
    public let line: Int
    public let column: Int

    public init(offset: Int, length: Int, line: Int, column: Int) {
        self.offset = offset
        self.length = length
        self.line = line
        self.column = column
    }

    public func contains(utf16Offset: Int) -> Bool {
        utf16Offset >= offset && utf16Offset <= offset + max(length, 0)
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

public enum ReferenceKind: String, Hashable, Codable, Sendable {
    case typeReference
    case call
    case memberAccess
    case conformance
    case importModule
    case macroUse
    case resourceLiteral
    case frameworkConvention
    case identifier
}

public struct SymbolReference: Hashable, Codable, Sendable {
    public let name: String
    public let filePath: String
    public let range: SourceRange
    public let enclosingSymbol: String?
    public let kind: ReferenceKind
    public let qualifier: String?

    public init(
        name: String,
        filePath: String,
        range: SourceRange,
        enclosingSymbol: String? = nil,
        kind: ReferenceKind = .identifier,
        qualifier: String? = nil
    ) {
        self.name = name
        self.filePath = filePath
        self.range = range
        self.enclosingSymbol = enclosingSymbol
        self.kind = kind
        self.qualifier = qualifier
    }
}

public struct OutlineNode: Identifiable, Hashable, Sendable {
    public let id: String
    public let declaration: SymbolDeclaration
    public let children: [OutlineNode]

    public init(declaration: SymbolDeclaration, children: [OutlineNode] = []) {
        self.id = declaration.id
        self.declaration = declaration
        self.children = children
    }
}

public enum DestinationKind: String, Hashable, Codable, Sendable {
    case workspaceSource
    case dependencySource
    case interface
    case documentation
    case resource

    public var label: String {
        switch self {
        case .workspaceSource: "Workspace source"
        case .dependencySource: "Dependency source"
        case .interface: "Interface"
        case .documentation: "Documentation"
        case .resource: "Resource"
        }
    }
}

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

    public init(declaration: SymbolDeclaration, destinationKind: DestinationKind = .workspaceSource) {
        let context = declaration.enclosingSymbol.map { "\($0) · \(declaration.filePath):\(declaration.range.line)" }
            ?? "\(declaration.filePath):\(declaration.range.line)"
        self.init(
            id: declaration.id,
            title: declaration.name,
            subtitle: context,
            filePath: declaration.filePath,
            offset: declaration.range.offset,
            line: declaration.range.line,
            symbolKind: declaration.kind,
            destinationKind: destinationKind
        )
    }
}

/// Three-way navigation contract matching baseline/desired-state/00005-multilanguage-project-support.md.
public enum NavigationOutcome: Hashable, Sendable {
    case resolved(NavigationTarget)
    case ambiguous([NavigationTarget], reason: String)
    case unresolved(reason: String)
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

public struct FileIndexSnapshot: Hashable, Codable, Sendable {
    public let filePath: String
    public let language: LanguageID
    public let contentHash: String
    public let declarations: [SymbolDeclaration]
    public let references: [SymbolReference]
    public let imports: [String]
    public let java: JavaContext?
    public let frameworkCalls: [FrameworkCallSite]
    /// Python-only facts. `nil` for every other language and for indexes saved before Python support.
    public let python: PythonFileFacts?

    public init(
        filePath: String,
        language: LanguageID,
        contentHash: String,
        declarations: [SymbolDeclaration] = [],
        references: [SymbolReference] = [],
        imports: [String] = [],
        frameworkCalls: [FrameworkCallSite] = [],
        java: JavaContext? = nil,
        python: PythonFileFacts? = nil
    ) {
        self.filePath = filePath
        self.language = language
        self.contentHash = contentHash
        self.declarations = declarations
        self.references = references
        self.imports = imports
        self.java = java
        self.frameworkCalls = frameworkCalls
        self.python = python
    }

    private enum CodingKeys: String, CodingKey {
        case filePath, language, contentHash, declarations, references, imports, java, frameworkCalls, python
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.filePath = try c.decode(String.self, forKey: .filePath)
        self.language = try c.decode(LanguageID.self, forKey: .language)
        self.contentHash = try c.decode(String.self, forKey: .contentHash)
        self.declarations = try c.decode([SymbolDeclaration].self, forKey: .declarations)
        self.references = try c.decode([SymbolReference].self, forKey: .references)
        self.imports = try c.decode([String].self, forKey: .imports)
        self.java = try c.decodeIfPresent(JavaContext.self, forKey: .java)
        self.frameworkCalls = try c.decode([FrameworkCallSite].self, forKey: .frameworkCalls)
        self.python = try c.decodeIfPresent(PythonFileFacts.self, forKey: .python)
    }
}

public extension LanguageProvider {
    func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        FileIndexSnapshot(filePath: path, language: descriptor.id, contentHash: contentHash)
    }
}
