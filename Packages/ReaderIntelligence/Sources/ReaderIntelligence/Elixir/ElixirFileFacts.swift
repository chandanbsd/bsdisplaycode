import Foundation

/// What an Elixir file states beyond its declarations and references. The resolver joins these facts from every file,
/// because a module can bring names into another one with `use`.
public struct ElixirFileFacts: Hashable, Codable, Sendable {
    public struct Module: Hashable, Codable, Sendable {
        public let name: String
        /// The body, in UTF-16 offsets.
        public let start: Int
        public let end: Int
    }

    /// An `alias`, `import`, `use` or `require`.
    public struct Directive: Hashable, Codable, Sendable {
        public enum Kind: String, Hashable, Codable, Sendable {
            case alias
            case `import`
            case use
        }

        public let kind: Kind
        /// The full name, as far as the file's own aliases tell.
        public let module: String
        /// For an alias, the name that stands for the module.
        public let name: String?
        /// For an import, the functions it is limited to, or those it leaves out.
        public let only: [String]?
        public let except: [String]?
        /// For `use MyAppWeb, :controller` and `use MyAppWeb, live_view: []`, the name that follows the module.
        public let argument: String?
        /// Where it applies, in UTF-16 offsets.
        public let visibleFrom: Int
        public let visibleTo: Int
        /// The function whose `quote` has it. It then applies where that code is put.
        public let quotedIn: String?
    }

    /// A variable, from the place that gives it its value.
    public struct Binding: Hashable, Codable, Sendable {
        public let name: String
        public let range: SourceRange
        public let visibleFrom: Int
        public let visibleTo: Int
        /// The struct that it holds, when the code says so: `%Order{} = order`.
        public let type: String?

        func isVisible(at offset: Int) -> Bool { offset >= visibleFrom && offset < visibleTo }
    }

    /// A name that a template reads with `@name`: where a component declares it, or where a function assigns it.
    public struct Assign: Hashable, Codable, Sendable {
        public let name: String
        public let range: SourceRange
        /// Whether it is an `attr` or `slot`, which belongs to the next function.
        public let isDeclared: Bool
        /// The template that a controller's `render` gives it to, such as `show`.
        public let template: String?
    }

    /// Template files that a module turns into functions, by a path relative to its file.
    public struct TemplatePattern: Hashable, Codable, Sendable {
        public let module: String
        public let pattern: String
    }

    public var modules: [Module] = []
    public var directives: [Directive] = []
    public var bindings: [Binding] = []
    /// By declaration offset: the fewest arguments a function takes, and the most.
    public var arities: [Int: [Int]] = [:]
    /// By offset: the definitions whose name is computed, as in `def unquote(name)(value)`, with their arities.
    public var generated: [Int: [Int]] = [:]
    /// By reference offset: how many arguments a call has, with what a pipe or a block adds.
    public var callArities: [Int: Int] = [:]
    /// The functions whose code a function's `quote` puts in with `unquote(name())`.
    public var quotedCalls: [String: [String]] = [:]
    public var assigns: [Assign] = []
    public var templates: [TemplatePattern] = []
    public var callSites: [CallSite] = []
    /// The string a module gives to a macro, such as the table in `schema "orders" do`.
    public var stringConstants: [StringConstant] = []

    public init() {}
}
