import Foundation

/// What a Rust file states beyond its declarations and references. The resolver joins these facts from every
/// file, because a type, its `impl` blocks and its module can all be in different ones.
///
/// A scope is the qualified name of the item a fact is written in, such as `tests::Order::new`, and empty for the
/// file itself. Types and expressions are kept in the short text that `RustExpression` reads.
public struct RustFileFacts: Hashable, Codable, Sendable {
    /// `mod name;`, or `mod name { ... }`.
    public struct Module: Hashable, Codable, Sendable {
        public let name: String
        public let scope: String
        public let isInline: Bool
        public let isPublic: Bool
        /// The file that a `#[path = "..."]` attribute names.
        public let path: String?
    }

    /// One name that a `use` or `extern crate` item brings in.
    public struct Use: Hashable, Codable, Sendable {
        public let path: [String]
        /// The name it has here. `nil` for a glob.
        public let name: String?
        public let scope: String
        public let isPublic: Bool
        /// Whether it is `#[macro_use] extern crate`, which brings in every macro and nothing else.
        public var isForMacros = false

        public var isGlob: Bool { name == nil }
    }

    /// `crate_root!();` or `bitflags! { ... }`.
    ///
    /// A macro without parameters stands for the text of its body. The items in that body are declared in a scope
    /// named like the call, `crate_root!`, and belong to every module that calls it.
    public struct ItemMacro: Hashable, Codable, Sendable {
        public struct Argument: Hashable, Codable, Sendable {
            public let name: String
            public let range: SourceRange
        }

        public let name: String
        public let scope: String
        public let hasArguments: Bool
        /// The names it is given. `handler!(get, GET)` probably makes something called `get`.
        public let arguments: [Argument]
    }

    /// An `impl` block. Its declaration and those of its members say where it is.
    public struct Implementation: Hashable, Codable, Sendable {
        /// The type it is for, such as `Order` or `Page<T>`.
        public let target: String
        /// The trait it implements, if any.
        public let trait: String?
        public let scope: String
        public let start: Int
        public let end: Int
        public let typeParameters: [String]
        /// Whether it is for every type there is, as `impl<T> Named for T`, or for those within bounds. `nil` when it
        /// is for one type, which `&T` also is.
        public let blanket: Blanket?

        public enum Blanket: String, Hashable, Codable, Sendable {
            case everyType
            case withinBounds
        }

        func contains(_ offset: Int) -> Bool { offset >= start && offset < end }
    }

    /// A name that is not a declaration a reader searches for: a parameter, a variable or a type parameter.
    public struct Binding: Hashable, Codable, Sendable {
        public enum Kind: String, Hashable, Codable, Sendable {
            case parameter
            case variable
            case typeParameter
        }

        public let name: String
        public let kind: Kind
        public let range: SourceRange
        /// Where the name can be used, in UTF-16 offsets.
        public let visibleFrom: Int
        public internal(set) var visibleTo: Int
        /// The written type, or the bounds of a type parameter joined by `+`.
        public let type: String?
        /// The expression the name gets its value from, when no type is written.
        public let value: String?

        func isVisible(at offset: Int) -> Bool { offset >= visibleFrom && offset < visibleTo }
    }

    public var modules: [Module] = []
    public var uses: [Use] = []
    public var implementations: [Implementation] = []
    public var bindings: [Binding] = []
    /// Macros called where items stand, with the scope of each call and whether it passes anything.
    public var itemMacros: [ItemMacro] = []
    /// By declaration offset: the type of a field or constant, what a function returns, and what an alias stands for.
    public var types: [Int: String] = [:]
    /// By declaration offset: the types a tuple struct or tuple variant holds.
    public var payloads: [Int: [String]] = [:]
    /// By declaration offset: the names of a type's or function's own type parameters.
    public var typeParameters: [Int: [String]] = [:]
    public var callSites: [CallSite] = []

    public init() {}
}
