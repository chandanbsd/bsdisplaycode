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
    /// `OrderItem` to `order_item`. Needs schema version 3.
    case snakeCase
    /// `order_item` to `order_items`, by the regular English endings. Needs schema version 3.
    case plural

    var needsVersion3: Bool { self == .snakeCase || self == .plural }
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
    /// Counted from the first argument, or from the end when negative: `-1` is the last one, which needs schema
    /// version 3, and those before it need version 4.
    public let index: Int?
    public let label: String?

    public init(index: Int? = nil, label: String? = nil) {
        self.index = index
        self.label = label
    }

    func matches(_ argument: CallArgument, of call: CallSite) -> Bool {
        if let label, argument.label == label { return true }
        // A keyword argument is only chosen by its keyword, so `render(template_name="a")` is not read as
        // the positional slot it happens to sit in.
        guard let index, argument.label == nil else { return false }
        return argument.index == (index < 0 ? call.argumentCount + index : index)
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
    /// A literal names a field of a type, such as `Preload("Orders")`. Needs schema version 3.
    case field
    /// A literal names what another call has under the same literal: `pipe_through :browser` and `pipeline :browser do`,
    /// or an event and the function clause that waits for it. Needs schema version 4.
    case label
}

/// A route that a call such as Phoenix's `resources` makes, without writing it out.
public struct FrameworkRouteAction: Hashable, Codable, Sendable {
    /// The function that serves it, and the name that `only` and `except` give it.
    public let name: String
    public let method: String
    /// What follows the path of the call, such as `/:id/edit`.
    public let path: String

    public init(name: String, method: String, path: String) {
        self.name = name
        self.method = method
        self.path = path
    }
}

/// A relationship between a literal in a call and a declaration or file, which a framework establishes by
/// convention. Pure data: it can name callees and shapes to match, and it can never run anything.
public struct FrameworkRelationRule: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let description: String
    public let kind: FrameworkRelationKind
    /// The language whose code the rule reads. Rules written before schema version 3 are about Python.
    public let language: LanguageID
    /// Names the call must resolve to, spelled as the language spells them: `flask.Flask.route`,
    /// `axum::Router::route` or `github.com/gin-gonic/gin.RouterGroup.GET`. In Go, `tag:gorm` is the field tag
    /// `gorm`. In Elixir, `def:handle_event` is a clause of a function that waits for a literal, and `attribute:phx-click`
    /// an attribute in a template. A project's own `render` is left alone. Only a framework that is copied into the workspace, as Go's `vendor`
    /// does, keeps its full names there.
    public let callees: [String]
    /// The argument holding the literal.
    public let argument: FrameworkArgumentSelector
    /// For a route call, the argument holding the view. When nil the route decorates its view.
    public let handlerArgument: FrameworkArgumentSelector?
    /// Calls that wrap the view inside its argument, such as `get` in axum's `get(list).post(create)`.
    public let handlerWrappers: [String]
    /// Calls chained after a route call whose arguments hold the view, such as `route` in Actix's
    /// `resource("/orders").route(...)`.
    public let handlerCalls: [String]
    /// The argument that names a function of the view, when the view is a module, as in `get "/", PageController, :home`.
    public let handlerMember: FrameworkArgumentSelector?
    /// The routes that one call makes. The arguments `only` and `except` choose among them.
    public let actions: [FrameworkRouteAction]
    /// For `label`: the calls that have the literal at the other end.
    public let labelCallees: [String]
    /// For `resource`: workspace-relative patterns using `{value}`. `{module}` is the last name of the module around the
    /// call, in small letters with underscores.
    public let targetPatterns: [String]
    /// What `{module}` leaves out at the end of the name, such as `Controller`.
    public let moduleSuffix: String?
    /// For `resource`, applied to the literal. For `table`, applied to a type's name to get the table it has
    /// unless it says otherwise.
    public let transforms: [ValueTransform]
    /// For `table`: the constant or method in which a type names its table.
    public let tableNameMember: String
    /// For `symbol`: the kinds of declaration that can be named, such as `class` and `function`.
    public let symbolKinds: [SymbolKind]
    /// For a route's view: calls to drop from the end of the name, such as `.as_view`.
    public let stripSuffixes: [String]
    /// For `endpoint`: the keyword argument of a route call that labels it, such as `name`. When nil the
    /// literal names a route's handler function.
    public let routeLabel: String?
    public let destinationKind: DestinationKind

    public init(
        id: String, description: String, kind: FrameworkRelationKind, language: LanguageID = .python,
        callees: [String], argument: FrameworkArgumentSelector, handlerArgument: FrameworkArgumentSelector? = nil,
        handlerWrappers: [String] = [], handlerCalls: [String] = [], handlerMember: FrameworkArgumentSelector? = nil,
        actions: [FrameworkRouteAction] = [], labelCallees: [String] = [], targetPatterns: [String] = [], moduleSuffix: String? = nil,
        transforms: [ValueTransform] = [.identity], tableNameMember: String = Self.pythonTableNameMember,
        symbolKinds: [SymbolKind] = [], stripSuffixes: [String] = [], routeLabel: String? = nil,
        destinationKind: DestinationKind = .workspaceSource
    ) {
        self.id = id
        self.description = description
        self.kind = kind
        self.language = language
        self.callees = callees
        self.argument = argument
        self.handlerArgument = handlerArgument
        self.handlerWrappers = handlerWrappers
        self.handlerCalls = handlerCalls
        self.handlerMember = handlerMember
        self.actions = actions
        self.labelCallees = labelCallees
        self.targetPatterns = targetPatterns
        self.moduleSuffix = moduleSuffix
        self.transforms = transforms
        self.tableNameMember = tableNameMember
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
        self.language = try c.decodeIfPresent(LanguageID.self, forKey: .language) ?? .python
        self.callees = try c.decode([String].self, forKey: .callees)
        self.argument = try c.decode(FrameworkArgumentSelector.self, forKey: .argument)
        self.handlerArgument = try c.decodeIfPresent(FrameworkArgumentSelector.self, forKey: .handlerArgument)
        self.handlerWrappers = try c.decodeIfPresent([String].self, forKey: .handlerWrappers) ?? []
        self.handlerCalls = try c.decodeIfPresent([String].self, forKey: .handlerCalls) ?? []
        self.handlerMember = try c.decodeIfPresent(FrameworkArgumentSelector.self, forKey: .handlerMember)
        self.actions = try c.decodeIfPresent([FrameworkRouteAction].self, forKey: .actions) ?? []
        self.labelCallees = try c.decodeIfPresent([String].self, forKey: .labelCallees) ?? []
        self.targetPatterns = try c.decodeIfPresent([String].self, forKey: .targetPatterns) ?? []
        self.moduleSuffix = try c.decodeIfPresent(String.self, forKey: .moduleSuffix)
        self.transforms = try c.decodeIfPresent([ValueTransform].self, forKey: .transforms) ?? [.identity]
        self.tableNameMember = try c.decodeIfPresent(String.self, forKey: .tableNameMember) ?? Self.pythonTableNameMember
        self.symbolKinds = try c.decodeIfPresent([SymbolKind].self, forKey: .symbolKinds) ?? []
        self.stripSuffixes = try c.decodeIfPresent([String].self, forKey: .stripSuffixes) ?? []
        self.routeLabel = try c.decodeIfPresent(String.self, forKey: .routeLabel)
        self.destinationKind = try c.decodeIfPresent(DestinationKind.self, forKey: .destinationKind) ?? .workspaceSource
    }

    public static let pythonTableNameMember = "__tablename__"

    /// Whether the rule uses anything that schema version 2 does not have.
    var needsVersion3: Bool {
        language != .python || kind == .field || !handlerWrappers.isEmpty || !handlerCalls.isEmpty
            || tableNameMember != Self.pythonTableNameMember
            || [argument, handlerArgument].contains { ($0?.index ?? 0) < 0 }
            || transforms.contains(where: \.needsVersion3)
    }

    /// Whether the rule uses anything that schema version 3 does not have.
    var needsVersion4: Bool {
        language == .elixir || language == .lua || kind == .label || handlerMember != nil || !actions.isEmpty || !labelCallees.isEmpty
            || [argument, handlerArgument].contains { ($0?.index ?? 0) < -1 } || moduleSuffix != nil || targetPatterns.contains { $0.contains("{module}") }
    }
}

/// The type a framework's function returns. The reader sees a framework's source only after it is downloaded, so
/// a pack says what `gin.Default()` or `Router::new()` makes, and calls on the result can then be recognised.
public struct FrameworkResultRule: Hashable, Codable, Sendable {
    public let language: LanguageID
    /// Functions as their language spells them, each one written out. A function that no pack lists is looked up in
    /// the framework's own source.
    public let callees: [String]
    public let type: String

    public init(language: LanguageID, callees: [String], type: String) {
        self.language = language
        self.callees = callees
        self.type = type
    }
}

/// What a module of a framework imports into one that says `use`. The reader sees a framework's source only after it is
/// downloaded, so a pack says where names such as `get` in a Phoenix router come from. Needs schema version 4.
public struct FrameworkImportRule: Hashable, Codable, Sendable {
    public let language: LanguageID
    /// The module that is used.
    public let module: String
    public let imports: [String]

    public init(language: LanguageID, module: String, imports: [String]) {
        self.language = language
        self.module = module
        self.imports = imports
    }
}

/// A call whose block stands for a part of a path and of a module's name, as in `scope "/admin", MyAppWeb.Admin do`.
/// Needs schema version 4.
public struct FrameworkScopeRule: Hashable, Codable, Sendable {
    public let language: LanguageID
    public let callees: [String]
    /// The argument with the path that goes before those in the block.
    public let path: FrameworkArgumentSelector?
    /// The argument with the module whose name goes before those in the block.
    public let module: FrameworkArgumentSelector?

    public init(
        language: LanguageID, callees: [String], path: FrameworkArgumentSelector? = nil, module: FrameworkArgumentSelector? = nil
    ) {
        self.language = language
        self.callees = callees
        self.path = path
        self.module = module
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
    /// The newest schema this build reads. Version 2 adds `relations`. Version 3 lets them read languages other
    /// than Python, adds the `field` kind and the ways those languages write a route's view, and adds `results`.
    /// Version 4 adds Elixir and Lua, the `label` kind, views that are a function of a module, calls that make several
    /// routes, `imports` and `scopes`. Packs written for an earlier version use none of that and are read exactly as
    /// before.
    public static let currentSchemaVersion = 4
    public static let supportedSchemaVersions = 1...currentSchemaVersion

    public let schemaVersion: Int
    public let id: String
    public let displayName: String
    public let origin: FrameworkRuleOrigin
    public let license: String?
    public let detection: FrameworkDetection
    public let rules: [FrameworkConventionRule]
    public let relations: [FrameworkRelationRule]
    public let results: [FrameworkResultRule]
    public let imports: [FrameworkImportRule]
    public let scopes: [FrameworkScopeRule]

    public init(
        schemaVersion: Int? = nil,
        id: String,
        displayName: String,
        origin: FrameworkRuleOrigin = .builtIn,
        license: String? = nil,
        detection: FrameworkDetection = FrameworkDetection(),
        rules: [FrameworkConventionRule] = [],
        relations: [FrameworkRelationRule] = [],
        results: [FrameworkResultRule] = [],
        imports: [FrameworkImportRule] = [],
        scopes: [FrameworkScopeRule] = []
    ) {
        // A pack keeps the earliest version that has everything it uses.
        let needsVersion3 = !results.isEmpty || relations.contains(where: \.needsVersion3)
        let needsVersion4 = !imports.isEmpty || !scopes.isEmpty || relations.contains(where: \.needsVersion4)
            || results.contains { $0.language == .elixir || $0.language == .lua }
        self.schemaVersion = schemaVersion ?? (needsVersion4 ? 4 : needsVersion3 ? 3 : relations.isEmpty ? 1 : 2)
        self.relations = relations
        self.results = results
        self.imports = imports
        self.scopes = scopes
        self.id = id
        self.displayName = displayName
        self.origin = origin
        self.license = license
        self.detection = detection
        self.rules = rules
    }

    func withOrigin(_ origin: FrameworkRuleOrigin) -> FrameworkRulePack {
        FrameworkRulePack(
            schemaVersion: schemaVersion, id: id, displayName: displayName, origin: origin, license: license,
            detection: detection, rules: rules, relations: relations, results: results, imports: imports, scopes: scopes
        )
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
        self.results = try container.decodeIfPresent([FrameworkResultRule].self, forKey: .results) ?? []
        self.imports = try container.decodeIfPresent([FrameworkImportRule].self, forKey: .imports) ?? []
        self.scopes = try container.decodeIfPresent([FrameworkScopeRule].self, forKey: .scopes) ?? []
    }
}
