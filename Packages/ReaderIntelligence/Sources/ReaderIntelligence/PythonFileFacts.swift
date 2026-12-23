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

    public init(
        localName: String?, module: String, level: Int = 0, member: String? = nil, isStar: Bool = false,
        bindsTopLevelOnly: Bool = false, range: SourceRange, scope: String = ""
    ) {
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

/// Facts about one Python file that the shared `FileIndexSnapshot` fields cannot carry.
public struct PythonFileFacts: Hashable, Codable, Sendable {
    public let imports: [PythonImport]
    public let bindings: [PythonBinding]
    /// The string items of a module-level `__all__` list or tuple, or `nil` when there is none.
    public let allNames: [String]?
    public let moduleDocumentation: String?

    public init(
        imports: [PythonImport] = [], bindings: [PythonBinding] = [], allNames: [String]? = nil,
        moduleDocumentation: String? = nil
    ) {
        self.imports = imports
        self.bindings = bindings
        self.allNames = allNames
        self.moduleDocumentation = moduleDocumentation
    }
}
