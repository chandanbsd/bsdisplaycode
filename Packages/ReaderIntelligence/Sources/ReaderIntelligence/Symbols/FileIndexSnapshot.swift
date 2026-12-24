import Foundation

/// Everything the index knows about one file.
public struct FileIndexSnapshot: Hashable, Codable, Sendable {
    public let filePath: String
    public let language: LanguageID
    public let contentHash: String
    public let declarations: [SymbolDeclaration]
    public let references: [SymbolReference]
    public let imports: [String]
    public let java: JavaFileFacts?
    public let frameworkCalls: [FrameworkCallSite]
    /// Python-only facts. `nil` for every other language and for indexes saved before Python support.
    public let python: PythonFileFacts?
    public let rust: RustFileFacts?
    public let go: GoFileFacts?
    public let elixir: ElixirFileFacts?
    public let lua: LuaFileFacts?

    public init(
        filePath: String,
        language: LanguageID,
        contentHash: String,
        declarations: [SymbolDeclaration] = [],
        references: [SymbolReference] = [],
        imports: [String] = [],
        frameworkCalls: [FrameworkCallSite] = [],
        java: JavaFileFacts? = nil,
        python: PythonFileFacts? = nil,
        rust: RustFileFacts? = nil,
        go: GoFileFacts? = nil,
        elixir: ElixirFileFacts? = nil,
        lua: LuaFileFacts? = nil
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
        self.rust = rust
        self.go = go
        self.elixir = elixir
        self.lua = lua
    }

    private enum CodingKeys: String, CodingKey {
        case filePath, language, contentHash, declarations, references, imports, java, frameworkCalls, python, rust, go, elixir, lua
    }

    /// A reference without the file path it shares with its snapshot, written as one array
    /// (`[name, offset, length, line, column, enclosing, kind, qualifier]`). A large project holds
    /// hundreds of thousands of references, so keys and a repeated path would otherwise dominate the cache.
    private struct CompactReference: Codable {
        let reference: SymbolReference

        init(_ reference: SymbolReference) { self.reference = reference }

        func encode(to encoder: Encoder) throws {
            var c = encoder.unkeyedContainer()
            try c.encode(reference.name)
            try c.encode(reference.range.offset)
            try c.encode(reference.range.length)
            try c.encode(reference.range.line)
            try c.encode(reference.range.column)
            try c.encode(reference.enclosingSymbol)
            try c.encode(reference.kind.rawValue)
            try c.encode(reference.qualifier)
        }

        init(from decoder: Decoder) throws {
            // The path is filled in by the snapshot that owns this reference.
            var c = try decoder.unkeyedContainer()
            let name = try c.decode(String.self)
            let offset = try c.decode(Int.self)
            let length = try c.decode(Int.self)
            let line = try c.decode(Int.self)
            let column = try c.decode(Int.self)
            let enclosing = try c.decode(String?.self)
            let kind = ReferenceKind(rawValue: try c.decode(String.self)) ?? .identifier
            let qualifier = try c.decode(String?.self)
            self.reference = SymbolReference(
                name: name, filePath: "", range: SourceRange(offset: offset, length: length, line: line, column: column),
                enclosingSymbol: enclosing, kind: kind, qualifier: qualifier
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(filePath, forKey: .filePath)
        try c.encode(language, forKey: .language)
        try c.encode(contentHash, forKey: .contentHash)
        try c.encode(declarations, forKey: .declarations)
        try c.encode(references.map(CompactReference.init), forKey: .references)
        try c.encode(imports, forKey: .imports)
        try c.encodeIfPresent(java, forKey: .java)
        try c.encode(frameworkCalls, forKey: .frameworkCalls)
        try c.encodeIfPresent(python, forKey: .python)
        try c.encodeIfPresent(rust, forKey: .rust)
        try c.encodeIfPresent(go, forKey: .go)
        try c.encodeIfPresent(elixir, forKey: .elixir)
        try c.encodeIfPresent(lua, forKey: .lua)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let path = try c.decode(String.self, forKey: .filePath)
        self.filePath = path
        self.language = try c.decode(LanguageID.self, forKey: .language)
        self.contentHash = try c.decode(String.self, forKey: .contentHash)
        self.declarations = try c.decode([SymbolDeclaration].self, forKey: .declarations)
        // Equal names and scopes are stored once, so a reloaded index is no larger than a fresh one.
        var interned: [String: String] = [:]
        func intern(_ text: String) -> String {
            if let existing = interned[text] { return existing }
            interned[text] = text
            return text
        }
        self.references = try c.decode([CompactReference].self, forKey: .references).map { compact in
            let r = compact.reference
            return SymbolReference(
                name: intern(r.name), filePath: path, range: r.range, enclosingSymbol: r.enclosingSymbol.map(intern),
                kind: r.kind, qualifier: r.qualifier.map(intern)
            )
        }
        self.imports = try c.decode([String].self, forKey: .imports)
        self.java = try c.decodeIfPresent(JavaFileFacts.self, forKey: .java)
        self.frameworkCalls = try c.decode([FrameworkCallSite].self, forKey: .frameworkCalls)
        self.python = try c.decodeIfPresent(PythonFileFacts.self, forKey: .python)
        self.rust = try c.decodeIfPresent(RustFileFacts.self, forKey: .rust)
        self.go = try c.decodeIfPresent(GoFileFacts.self, forKey: .go)
        self.elixir = try c.decodeIfPresent(ElixirFileFacts.self, forKey: .elixir)
        self.lua = try c.decodeIfPresent(LuaFileFacts.self, forKey: .lua)
    }
}
