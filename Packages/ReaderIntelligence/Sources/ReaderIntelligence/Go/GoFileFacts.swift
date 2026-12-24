import Foundation

/// What a Go file states beyond its declarations and references. The resolver joins these facts from every file of
/// a package, because methods can be anywhere in it.
///
/// Types and expressions are kept in the short text that `GoTypeText` and `GoExpression` read.
public struct GoFileFacts: Hashable, Codable, Sendable {
    public struct Import: Hashable, Codable, Sendable {
        public let path: String
        /// The name written before the path: an alias, `.` or `_`.
        public let alias: String?
    }

    /// A name that is not a declaration a reader searches for: a parameter, a local variable or a type parameter.
    public struct Binding: Hashable, Codable, Sendable {
        public enum Kind: String, Hashable, Codable, Sendable {
            case parameter
            case variable
            case typeParameter
            /// A field of a struct without a name, such as the cases of a table-driven test. It is reached through a
            /// value and never by its name alone.
            case field
        }

        public let name: String
        public let kind: Kind
        public let range: SourceRange
        /// Where the name can be used, in UTF-16 offsets. A field starts at its struct's brace, which identifies it.
        public let visibleFrom: Int
        public let visibleTo: Int
        /// The written type, or the constraint of a type parameter.
        public let type: String?
        /// The expression the name gets its value from, when no type is written.
        public let value: String?

        func isVisible(at offset: Int) -> Bool { offset >= visibleFrom && offset < visibleTo }
    }

    public var package = ""
    public var imports: [Import] = []
    public var bindings: [Binding] = []
    /// By declaration offset: the type of a field, variable or constant, a function's signature, or what a type is
    /// defined as.
    public var types: [Int: String] = [:]
    /// By declaration offset: the expression that gives a package's variable its value, when no type is written.
    public var values: [Int: String] = [:]
    /// By declaration offset: the names of a type's or function's type parameters.
    public var typeParameters: [Int: [String]] = [:]
    public var callSites: [CallSite] = []
    /// Methods that do nothing but return a string, such as GORM's `TableName`.
    public var stringConstants: [StringConstant] = []

    public init() {}
}
