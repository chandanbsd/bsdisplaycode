import Foundation

/// One argument of a call that the framework rules can use: a plain string, a list of plain strings, or a
/// name such as `views.orders`, `handlers::list` or `OrderView.as_view`.
public struct CallArgument: Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case string
        case stringList
        case name
    }

    /// Position among the call's arguments. A keyword argument keeps the position it was written at.
    public let index: Int
    public let label: String?
    public let kind: Kind
    /// The literal's text, the list's items joined by commas, or the name without a trailing call.
    public let value: String
    /// The literal, the list, or the last segment of the name.
    public let range: SourceRange
    /// For a name, the range of each segment, so the reader can resolve a prefix of it.
    public let segments: [SourceRange]
    /// For a name passed to a call inside the argument, the calls that lead to it: `["get", "post"]` for
    /// `create` in `get(list).post(create)`. Empty when the name is the argument itself.
    public let wrappers: [String]

    public init(
        index: Int, label: String?, kind: Kind, value: String, range: SourceRange, segments: [SourceRange] = [],
        wrappers: [String] = []
    ) {
        self.index = index
        self.label = label
        self.kind = kind
        self.value = value
        self.range = range
        self.segments = segments
        self.wrappers = wrappers
    }
}

/// A call, attribute or field tag with an argument that framework rules can read. They connect a route
/// string, a template name or a model name to the declaration or file it names.
public struct CallSite: Hashable, Codable, Sendable {
    /// The callee as written, such as `app.route` or `render_template`.
    public let callee: String
    /// The last name of the callee. A reference starts here, so the resolver can say what is called.
    public let calleeRange: SourceRange
    /// Qualified name of the scope the call is in. Empty for module level.
    public let scope: String
    public let arguments: [CallArgument]
    /// How many arguments the call has, including those a rule cannot read.
    public let argumentCount: Int
    /// Qualified name of the function or class this call decorates, when it is a decorator or an attribute.
    public var decorates: String?
    /// The block of code that the call is given, such as the routes in an Elixir `scope "/" do … end`.
    public let body: SourceRange?
    /// Where the callee starts of the call whose result this one is made on, such as `resource("/")` for
    /// `route` in `resource("/").route(...)`.
    public let chainedOn: Int?

    public init(
        callee: String, calleeRange: SourceRange, scope: String, arguments: [CallArgument], argumentCount: Int? = nil,
        decorates: String? = nil, body: SourceRange? = nil, chainedOn: Int? = nil
    ) {
        self.callee = callee
        self.calleeRange = calleeRange
        self.scope = scope
        self.arguments = arguments
        self.argumentCount = argumentCount ?? arguments.count
        self.decorates = decorates
        self.body = body
        self.chainedOn = chainedOn
    }
}

/// A string that a type or module fixes under a name, such as `__tablename__ = "orders"`, or a method that
/// does nothing but return one, such as Go's `TableName`.
public struct StringConstant: Hashable, Codable, Sendable {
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
