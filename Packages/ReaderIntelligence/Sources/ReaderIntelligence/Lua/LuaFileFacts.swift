import Foundation

/// What a Lua file states beyond its declarations and references. A table can be filled from many places, so the resolver
/// joins these facts from every file.
public struct LuaFileFacts: Hashable, Codable, Sendable {
    /// A local variable or parameter.
    struct Binding: Hashable, Codable, Sendable {
        let name: String
        let range: SourceRange
        let isParameter: Bool
        /// The values it can have, as far as the code writes them down.
        var values: [LuaExpression]
        /// The classes that an annotation names, such as `---@type Order`.
        var types: [String]
    }

    /// A field of a table, where it is set.
    struct Member: Hashable, Codable, Sendable {
        let name: String
        let range: SourceRange
        let values: [LuaExpression]
        let isFunction: Bool
        /// Whether it is called as `object:name()`.
        let isMethod: Bool
    }

    /// A class that an annotation declares: `---@class Order: Model`.
    struct Class: Hashable, Codable, Sendable {
        let name: String
        let range: SourceRange
        let parents: [String]
        /// The table that the annotation stands above.
        var table: String?
    }

    /// By the offset where each is declared.
    var bindings: [Int: Binding] = [:]
    /// By the table that has them: `L12` for the one in the variable declared there, with `.name` for one inside it, `T34`
    /// for one that is written out there, and `Gname` for a global one. `G` alone has the globals.
    var members: [String: [Member]] = [:]
    /// The metatables a table is given with `setmetatable`.
    var metatables: [String: [LuaExpression]] = [:]
    /// What each function gives back first, by the offset of the function.
    var returns: [Int: [LuaExpression]] = [:]
    /// The classes that `---@return` names, by the same offset.
    var returnTypes: [Int: [String]] = [:]
    /// The fields that `---@field` gives a class, with their types.
    var fields: [String: [Field]] = [:]
    var classes: [Class] = []
    /// What the file itself gives back, which is what `require` gives.
    var result: [LuaExpression] = []
    var callSites: [CallSite] = []

    struct Field: Hashable, Codable, Sendable {
        let name: String
        let range: SourceRange
        let types: [String]
    }

    public init() {}
}
