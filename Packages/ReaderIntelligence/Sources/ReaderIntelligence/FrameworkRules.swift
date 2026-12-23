import Foundation

/// Identifies a framework rule pack (built-in, community, or user-imported).
public enum FrameworkRuleOrigin: String, Hashable, Codable, Sendable {
    case builtIn
    case community
    case userImported
}

/// Safe literal transform applied when turning a captured string argument into a relative path.
public enum ValueTransform: String, Hashable, Codable, Sendable {
    case identity
    case dotsToSlashes
    case lowercase
    case uppercase
}

/// Declarative mapping from a source call/attribute pattern to workspace resource or source paths.
/// Pure data only: no scripts, no network access, no executable plugins.
public struct FrameworkConventionRule: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let description: String
    public let languages: [LanguageID]
    /// Literal call prefix such as `Image`, `Color`, `render`, or `view`.
    public let callName: String
    /// Optional 0-based named parameter label (e.g. `named` for `UIImage(named:)` or `localized` for `String(localized:)`).
    public let argumentLabel: String?
    /// Relative workspace path templates using `{value}` (e.g. `views/{value}.html` or `**/*.xcassets/{value}.imageset/Contents.json`).
    public let targetPatterns: [String]
    public let transforms: [ValueTransform]
    public let destinationKind: DestinationKind

    public init(
        id: String,
        description: String,
        languages: [LanguageID],
        callName: String,
        argumentLabel: String? = nil,
        targetPatterns: [String],
        transforms: [ValueTransform] = [.identity],
        destinationKind: DestinationKind = .resource
    ) {
        self.id = id
        self.description = description
        self.languages = languages
        self.callName = callName
        self.argumentLabel = argumentLabel
        self.targetPatterns = targetPatterns
        self.transforms = transforms
        self.destinationKind = destinationKind
    }
}

/// Which argument of a call a rule reads: by position, by keyword, or either (a keyword wins).
public struct FrameworkArgumentSelector: Hashable, Codable, Sendable {
    public let index: Int?
    public let label: String?

    public init(index: Int? = nil, label: String? = nil) {
        self.index = index
        self.label = label
    }

    func matches(_ argument: PythonCallArgument) -> Bool {
        if let label, argument.label == label { return true }
        // A keyword argument is only chosen by its keyword, so `render(template_name="a")` is not read as
        // the positional slot it happens to sit in.
        if let index, argument.label == nil, argument.index == index { return true }
        return false
    }
}

/// The relationship a relation rule follows from a literal in source code.
public enum FrameworkRelationKind: String, Hashable, Codable, Sendable {
    /// A literal names a file in the workspace, such as a template. Uses `targetPatterns`.
    case resource
    /// A literal names a class or function by name or dotted path, such as `"shop.Order"`.
    case symbol
    /// A literal names a module by its dotted path, such as `include("shop.urls")`.
    case module
    /// A literal names a table or a table column, such as `ForeignKey("orders.id")`.
    case table
    /// A literal names a route's endpoint: a handler function's name, or a route's label.
    case endpoint
    /// A literal is a route path. It leads to the view that serves it.
    case route
}

/// A relationship between a literal in a call and a declaration or file, which a framework establishes by
/// convention. Pure data: it can name callees and shapes to match, and it can never run anything.
public struct FrameworkRelationRule: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let description: String
    public let kind: FrameworkRelationKind
    /// Dotted names the call must resolve to, such as `flask.render_template` or `flask.Flask.route`. A
    /// call that resolves into the workspace never matches, so a project's own `render` is left alone.
    public let callees: [String]
    /// The argument holding the literal.
    public let argument: FrameworkArgumentSelector
    /// For a route call, the argument holding the view. When nil the route decorates its view.
    public let handlerArgument: FrameworkArgumentSelector?
    /// For `resource`: workspace-relative patterns using `{value}`.
    public let targetPatterns: [String]
    public let transforms: [ValueTransform]
    /// For `symbol`: the kinds of declaration that can be named, such as `class` and `function`.
    public let symbolKinds: [SymbolKind]
    /// For a route's view: calls to drop from the end of the name, such as `.as_view`.
    public let stripSuffixes: [String]
    /// For `endpoint`: the keyword argument of a route call that labels it, such as `name`. When nil the
    /// literal names a route's handler function.
    public let routeLabel: String?
    public let destinationKind: DestinationKind

    public init(
        id: String, description: String, kind: FrameworkRelationKind, callees: [String],
        argument: FrameworkArgumentSelector, handlerArgument: FrameworkArgumentSelector? = nil,
        targetPatterns: [String] = [], transforms: [ValueTransform] = [.identity], symbolKinds: [SymbolKind] = [],
        stripSuffixes: [String] = [], routeLabel: String? = nil, destinationKind: DestinationKind = .workspaceSource
    ) {
        self.id = id
        self.description = description
        self.kind = kind
        self.callees = callees
        self.argument = argument
        self.handlerArgument = handlerArgument
        self.targetPatterns = targetPatterns
        self.transforms = transforms
        self.symbolKinds = symbolKinds
        self.stripSuffixes = stripSuffixes
        self.routeLabel = routeLabel
        self.destinationKind = destinationKind
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(String.self, forKey: .id)
        self.description = try c.decode(String.self, forKey: .description)
        self.kind = try c.decode(FrameworkRelationKind.self, forKey: .kind)
        self.callees = try c.decode([String].self, forKey: .callees)
        self.argument = try c.decode(FrameworkArgumentSelector.self, forKey: .argument)
        self.handlerArgument = try c.decodeIfPresent(FrameworkArgumentSelector.self, forKey: .handlerArgument)
        self.targetPatterns = try c.decodeIfPresent([String].self, forKey: .targetPatterns) ?? []
        self.transforms = try c.decodeIfPresent([ValueTransform].self, forKey: .transforms) ?? [.identity]
        self.symbolKinds = try c.decodeIfPresent([SymbolKind].self, forKey: .symbolKinds) ?? []
        self.stripSuffixes = try c.decodeIfPresent([String].self, forKey: .stripSuffixes) ?? []
        self.routeLabel = try c.decodeIfPresent(String.self, forKey: .routeLabel)
        self.destinationKind = try c.decodeIfPresent(DestinationKind.self, forKey: .destinationKind) ?? .workspaceSource
    }
}

/// Detection criteria used to recognize which frameworks are active inside a workspace.
public struct FrameworkDetection: Hashable, Codable, Sendable {
    public let fileNames: [String]
    public let pathSuffixes: [String]
    public let importNames: [String]

    public init(
        fileNames: [String] = [],
        pathSuffixes: [String] = [],
        importNames: [String] = []
    ) {
        self.fileNames = fileNames
        self.pathSuffixes = pathSuffixes
        self.importNames = importNames
    }
}

/// A versioned, data-only collection of framework conventions.
public struct FrameworkRulePack: Identifiable, Hashable, Codable, Sendable {
    /// The newest schema this build reads. Version 2 adds `relations`. Packs written for version 1 have none
    /// and are read exactly as before.
    public static let currentSchemaVersion = 2
    public static let supportedSchemaVersions = 1...2

    public let schemaVersion: Int
    public let id: String
    public let displayName: String
    public let origin: FrameworkRuleOrigin
    public let license: String?
    public let detection: FrameworkDetection
    public let rules: [FrameworkConventionRule]
    public let relations: [FrameworkRelationRule]

    public init(
        schemaVersion: Int? = nil,
        id: String,
        displayName: String,
        origin: FrameworkRuleOrigin = .builtIn,
        license: String? = nil,
        detection: FrameworkDetection = FrameworkDetection(),
        rules: [FrameworkConventionRule] = [],
        relations: [FrameworkRelationRule] = []
    ) {
        // A pack that uses nothing from version 2 stays a version 1 pack.
        self.schemaVersion = schemaVersion ?? (relations.isEmpty ? 1 : 2)
        self.relations = relations
        self.id = id
        self.displayName = displayName
        self.origin = origin
        self.license = license
        self.detection = detection
        self.rules = rules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.id = try container.decode(String.self, forKey: .id)
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.origin = try container.decodeIfPresent(FrameworkRuleOrigin.self, forKey: .origin) ?? .userImported
        self.license = try container.decodeIfPresent(String.self, forKey: .license)
        self.detection = try container.decodeIfPresent(FrameworkDetection.self, forKey: .detection) ?? FrameworkDetection()
        self.rules = try container.decodeIfPresent([FrameworkConventionRule].self, forKey: .rules) ?? []
        self.relations = try container.decodeIfPresent([FrameworkRelationRule].self, forKey: .relations) ?? []
    }
}

/// Validation failure returned when importing or registering a malformed or unsafe rule pack.
public struct FrameworkRuleValidationError: Error, LocalizedError, Hashable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}
