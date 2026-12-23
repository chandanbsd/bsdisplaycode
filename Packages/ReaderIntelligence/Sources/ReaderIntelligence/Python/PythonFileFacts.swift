import Foundation

/// A name that an `import` statement binds. Imports are not symbol declarations, so symbol search is not
/// flooded with them, but the Python resolver needs them to follow a name to the module it came from.
public struct PythonImport: Hashable, Codable, Sendable {
    /// The name the statement binds. `nil` for `from m import *`.
    public let localName: String?
    /// The dotted module path without leading dots. May be empty for `from . import x`.
    public let module: String
    /// The number of leading dots of a relative import.
    public let level: Int
    /// The imported member for `from m import member`. `nil` for `import m`.
    public let member: String?
    public let isStar: Bool
    /// True for `import a.b.c` without an alias, which binds only `a`.
    public let bindsTopLevelOnly: Bool
    public let range: SourceRange
    /// Qualified name of the function or class the statement is in. Empty for module level.
    public let scope: String
    /// Where the imported member's own name sits in `from m import member as alias`.
    public let memberRange: SourceRange?

    public init(
        localName: String?, module: String, level: Int = 0, member: String? = nil, isStar: Bool = false,
        bindsTopLevelOnly: Bool = false, range: SourceRange, scope: String = "", memberRange: SourceRange? = nil
    ) {
        self.memberRange = memberRange
        self.localName = localName
        self.module = module
        self.level = level
        self.member = member
        self.isStar = isStar
        self.bindsTopLevelOnly = bindsTopLevelOnly
        self.range = range
        self.scope = scope
    }
}

/// A name bound in a function, module or class body that is not a symbol declaration: a parameter, a
/// loop or `with` target, a comprehension variable, a lambda parameter, a capture pattern.
public struct PythonBinding: Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case parameter
        case typeParameter
        case variable
        case loopTarget
        case withTarget
        case exceptTarget
        case comprehension
        case lambdaParameter
        case capture
        case walrus
    }

    public let name: String
    public let kind: Kind
    public let range: SourceRange
    /// Qualified name of the scope the name is bound in. Empty for module level.
    public let scope: String
    /// When set, the binding is visible only for references at or after `validFrom` and before `validTo`
    /// (comprehension variables and lambda parameters).
    public let validFrom: Int?
    public let validTo: Int?

    public init(
        name: String, kind: Kind, range: SourceRange, scope: String, validFrom: Int? = nil, validTo: Int? = nil
    ) {
        self.name = name
        self.kind = kind
        self.range = range
        self.scope = scope
        self.validFrom = validFrom
        self.validTo = validTo
    }

    public func isVisible(atOffset offset: Int) -> Bool {
        if let validFrom, offset < validFrom { return false }
        if let validTo, offset >= validTo { return false }
        return true
    }
}

/// What a name is known to hold, from an annotation or from `name = Callee(...)`. The resolver uses it to
/// follow `app.route` or `self.service.run` to a class's members. It is a hint, not type inference: a
/// callee that is not a class in the workspace or a dependency leaves the receiver unknown.
public struct PythonValueHint: Hashable, Codable, Sendable {
    /// Qualified name of the scope the name is bound in: empty for module level, a class name for class
    /// variables and instance attributes, a function name for locals and parameters.
    public let scope: String
    public let name: String
    /// A dotted name that should resolve to a class, such as `Flask` or `models.Model`.
    public let typeName: String
    public let range: SourceRange

    public init(scope: String, name: String, typeName: String, range: SourceRange) {
        self.scope = scope
        self.name = name
        self.typeName = typeName
        self.range = range
    }
}

/// One argument of a call that the framework rules can use: a plain string, a list of plain strings, or a
/// dotted name such as `views.orders` or `OrderView.as_view`.
public struct PythonCallArgument: Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case string
        case stringList
        case name
    }

    /// Position among the call's arguments. A keyword argument keeps the position it was written at.
    public let index: Int
    public let label: String?
    public let kind: Kind
    /// The literal's text, the list's items joined by commas, or the dotted name without a trailing call.
    public let value: String
    /// The literal, the list, or the last segment of the name.
    public let range: SourceRange
    /// For a dotted name, the range of each segment, so the reader can resolve a prefix of it.
    public let segments: [SourceRange]

    public init(index: Int, label: String?, kind: Kind, value: String, range: SourceRange, segments: [SourceRange] = []) {
        self.index = index
        self.label = label
        self.kind = kind
        self.value = value
        self.range = range
        self.segments = segments
    }
}

/// A call with at least one literal string argument. Framework rules read these to connect a route
/// string, a template name or a model name to the declaration or file it names.
public struct PythonCallSite: Hashable, Codable, Sendable {
    /// The callee as written, such as `app.route` or `render_template`.
    public let callee: String
    /// The last name of the callee. A reference starts here, so the resolver can say what is called.
    public let calleeRange: SourceRange
    /// Qualified name of the scope the call is in. Empty for module level.
    public let scope: String
    public let arguments: [PythonCallArgument]
    /// Qualified name of the function or class this call decorates, when it is a decorator.
    public var decorates: String?

    public init(callee: String, calleeRange: SourceRange, scope: String, arguments: [PythonCallArgument], decorates: String? = nil) {
        self.callee = callee
        self.calleeRange = calleeRange
        self.scope = scope
        self.arguments = arguments
        self.decorates = decorates
    }
}

/// A module- or class-level `name = "literal"`, such as `__tablename__ = "orders"`.
public struct PythonStringConstant: Hashable, Codable, Sendable {
    public let scope: String
    public let name: String
    public let value: String
    public let range: SourceRange

    public init(scope: String, name: String, value: String, range: SourceRange) {
        self.scope = scope
        self.name = name
        self.value = value
        self.range = range
    }
}

/// Facts about one Python file that the shared `FileIndexSnapshot` fields cannot carry.
public struct PythonFileFacts: Hashable, Codable, Sendable {
    public let imports: [PythonImport]
    public let bindings: [PythonBinding]
    /// The string items of a module-level `__all__` list or tuple, or `nil` when there is none.
    public let allNames: [String]?
    public let moduleDocumentation: String?
    public let valueHints: [PythonValueHint]
    public let callSites: [PythonCallSite]
    public let stringConstants: [PythonStringConstant]

    public init(
        imports: [PythonImport] = [], bindings: [PythonBinding] = [], allNames: [String]? = nil,
        moduleDocumentation: String? = nil, valueHints: [PythonValueHint] = [], callSites: [PythonCallSite] = [],
        stringConstants: [PythonStringConstant] = []
    ) {
        self.valueHints = valueHints
        self.callSites = callSites
        self.stringConstants = stringConstants
        self.imports = imports
        self.bindings = bindings
        self.allNames = allNames
        self.moduleDocumentation = moduleDocumentation
    }
}

extension PythonFileFacts {
    private enum CodingKeys: String, CodingKey {
        case imports, bindings, allNames, moduleDocumentation, valueHints, callSites, stringConstants
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.imports = try c.decode([PythonImport].self, forKey: .imports)
        self.bindings = try c.decode([PythonBinding].self, forKey: .bindings)
        self.allNames = try c.decodeIfPresent([String].self, forKey: .allNames)
        self.moduleDocumentation = try c.decodeIfPresent(String.self, forKey: .moduleDocumentation)
        self.valueHints = try c.decodeIfPresent([PythonValueHint].self, forKey: .valueHints) ?? []
        self.callSites = try c.decodeIfPresent([PythonCallSite].self, forKey: .callSites) ?? []
        self.stringConstants = try c.decodeIfPresent([PythonStringConstant].self, forKey: .stringConstants) ?? []
    }
}
