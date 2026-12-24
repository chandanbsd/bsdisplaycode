import Foundation

/// Reads one Lua file by its grammar, and records its declarations, references and facts. Which variable a name means is
/// decided here, because in Lua the text alone says it. Nothing is run.
struct LuaIndexer {
    /// In front of the offset of the local variable that a name means, as the qualifier of its reference.
    static let localPrefix = "="

    static func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        var indexer = LuaIndexer(source: source, path: path)
        indexer.readBlock()
        // A stray `end` closes nothing, and what follows it is still code.
        while indexer.position < indexer.list.count {
            indexer.position += 1
            indexer.readBlock()
        }
        indexer.declareClasses()
        return FileIndexSnapshot(
            filePath: path, language: .lua, contentHash: contentHash,
            declarations: indexer.declarations.sorted { $0.range.offset < $1.range.offset }, references: indexer.references,
            imports: Array(indexer.imports).sorted(), lua: indexer.facts
        )
    }

    let list: TokenList
    let path: String
    let stack = StackSpace()
    private let units: [UInt16]
    /// The `---` lines right above each token.
    let documentation: [Int: [CodeToken]]

    var position = 0
    /// The local variables that can be seen, from the outermost block in. Each has the offset of its declaration.
    var scopes: [[String: Int]] = [[:]]
    /// The table that a variable stands for, when that is the table of another one, as with `self`.
    var tables: [Int: String] = [:]
    /// Qualified name of the function being read, and whether that is one that a reader searches for.
    var function: String?
    /// The ends of the parentheses and braces that are being read.
    var openBrackets: [Int] = []
    /// The offsets of the functions being read, for what they return.
    var functions: [Int] = []
    var declarations: [SymbolDeclaration] = []
    var declared: Set<String> = []
    private var declaredOffsets: Set<Int> = []
    var references: [SymbolReference] = []
    var imports: Set<String> = []
    var facts = LuaFileFacts()

    private init(source: String, path: String) {
        self.path = path
        units = Array(source.utf16)
        var code: [CodeToken] = []
        var documentation: [Int: [CodeToken]] = [:]
        var pending: [CodeToken] = []
        for token in LuaLexer.tokenize(source) {
            if token.kind == .documentation {
                // A comment after code on the same line is about that code.
                if token.range.line != code.last?.range.line { pending.append(token) }
            } else if token.kind != .comment {
                if !pending.isEmpty { documentation[code.count] = pending }
                pending = []
                code.append(token)
            }
        }
        if !pending.isEmpty { documentation[code.count] = pending }
        list = TokenList(code)
        self.documentation = documentation
    }

    // MARK: - Tokens

    var isAtEnd: Bool { position >= list.count }
    func isAt(_ text: String) -> Bool { list.isAt(position, text) }

    /// Moves past the token when it is the expected one.
    @discardableResult
    mutating func take(_ text: String) -> Bool {
        guard isAt(text) else { return false }
        position += 1
        return true
    }

    func sourceText(_ range: Range<Int>, limit: Int = 200) -> String {
        let range = range.clamped(to: list.indices)
        guard !range.isEmpty else { return "" }
        let span = list.range(range)
        let text = String(decoding: units[span.offset..<span.end], as: UTF16.self).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.count > limit ? "\(text.prefix(limit))…" : text
    }

    // MARK: - Recording

    mutating func declare(
        _ name: String, at range: SourceRange, as kind: SymbolKind, in owner: String? = nil, signature: String, documentation: String? = nil,
        conformances: [String] = [], modifiers: [String] = []
    ) {
        // A field is declared where it is first set.
        guard kind != .property || declared.insert("\(owner ?? "").\(name)").inserted else { return }
        declaredOffsets.insert(range.offset)
        declarations.append(SymbolDeclaration(
            name: name, kind: kind, language: .lua, filePath: path, range: range, enclosingSymbol: owner, signature: signature,
            documentation: documentation, conformances: conformances, modifiers: modifiers
        ))
    }

    mutating func refer(to name: String, at range: SourceRange, as kind: ReferenceKind, qualifier: String? = nil) {
        guard !name.isEmpty else { return }
        references.append(SymbolReference(
            name: name, filePath: path, range: range, enclosingSymbol: function, kind: kind, qualifier: qualifier
        ))
    }

    /// Makes a name visible from here to the end of the innermost block.
    @discardableResult
    mutating func bind(_ index: Int, values: [LuaExpression] = [], types: [String] = [], isParameter: Bool = false) -> Int {
        let token = list[index]
        facts.bindings[token.range.offset] = LuaFileFacts.Binding(
            name: token.text, range: token.range, isParameter: isParameter, values: values, types: types
        )
        scopes[scopes.count - 1][token.text] = token.range.offset
        // The first two scopes are those of the file.
        if functions.isEmpty, scopes.count <= 2 { topLevel.insert(token.range.offset) }
        return token.range.offset
    }

    func local(named name: String) -> Int? { scopes.last { $0[name] != nil }?[name] }

    /// The key of the table that an expression is, in `LuaFileFacts.members`.
    func table(of expression: LuaExpression) -> String? {
        var key: String
        switch expression.base {
        case .local(let offset): key = tables[offset] ?? "L\(offset)"
        case .global(let name): key = "G\(name)"
        case .table(let offset): key = "T\(offset)"
        case .module, .function, .string: return nil
        }
        for step in expression.steps {
            guard case .member(let name) = step else { return nil }
            key += ".\(name)"
        }
        return key
    }

    // MARK: - Blocks and statements

    /// Reads statements up to a word that ends a block, and leaves that word.
    mutating func readBlock() {
        scopes.append([:])
        defer { scopes.removeLast() }
        while !isAtEnd, !["end", "else", "elseif", "until"].contains(where: isAt) { readStatement() }
    }

    /// Passes over what is nested too deep to be read: the rest of the innermost brackets, or of the file.
    mutating func skipDeepCode() {
        position = max(position, openBrackets.last ?? list.count)
    }

    private mutating func readStatement() {
        guard !stack.isLow else { return skipDeepCode() }
        let start = position
        switch list.text(position) {
        case "if" where isAt("if"):
            position += 1
            _ = readExpression()
            take("then")
            readBlock()
            while take("elseif") {
                _ = readExpression()
                take("then")
                readBlock()
            }
            if take("else") { readBlock() }
            take("end")
        case "while" where isAt("while"):
            position += 1
            _ = readExpression()
            take("do")
            readBlock()
            take("end")
        case "do" where isAt("do"):
            position += 1
            readBlock()
            take("end")
        case "for" where isAt("for"):
            readFor()
        case "repeat" where isAt("repeat"):
            readRepeat()
        case "function" where isAt("function"):
            readFunctionStatement()
        case "local" where isAt("local"):
            readLocal()
        case "return" where isAt("return"):
            readReturn()
        case "goto" where list.kind(position + 1) == .identifier && list[position].range.line == list[position + 1].range.line:
            position += 2
        case "::":
            position += 1
            if list.kind(position) == .identifier { position += 1 }
            take("::")
        default:
            readAssignmentOrCall()
        }
        // Text that is no statement must not stop the reader.
        if position == start { position += 1 }
    }

    private mutating func readFor() {
        position += 1
        var names: [Int] = []
        while list.isIdentifier(position) {
            names.append(position)
            position += 1
            if !take(",") { break }
        }
        if !take("=") { take("in") }
        _ = readExpressions()
        take("do")
        scopes.append([:])
        for name in names { bind(name) }
        readBlock()
        scopes.removeLast()
        take("end")
    }

    /// The condition after `until` sees the names of the block.
    private mutating func readRepeat() {
        position += 1
        scopes.append([:])
        while !isAtEnd, !["end", "else", "elseif", "until"].contains(where: isAt) { readStatement() }
        if take("until") { _ = readExpression() }
        scopes.removeLast()
    }

    private mutating func readReturn() {
        position += 1
        guard !isAtEnd, !["end", "else", "elseif", "until", ";"].contains(where: isAt) else { return }
        let values = readExpressions()
        guard let first = values.first else { return }
        if let function = functions.last {
            facts.returns[function, default: []] += first
        } else {
            facts.result += first
        }
    }

    private mutating func readLocal() {
        let start = position
        position += 1
        if take("function") {
            guard list.isIdentifier(position) else { return }
            let name = position
            let isTop = function == nil
            // A local function can call itself.
            let offset = bind(name)
            position += 1
            let body = readFunction(name: list.text(name), at: name, start: start, comment: start, isDeclared: isTop)
            facts.bindings[offset]?.values = [LuaExpression(.function(body))]
            return
        }
        var names: [Int] = []
        while list.isIdentifier(position) {
            names.append(position)
            position += 1
            // `<const>` and `<close>`
            if take("<") {
                position += 1
                take(">")
            }
            if !take(",") { break }
        }
        let annotations = LuaAnnotations(documentation[start] ?? [])
        // What is on the right cannot see the new names.
        let function = names.count == 1 && list.isAt(position, "=") && list.isAt(position + 1, "function") ? names[0] : nil
        pendingName = function.map { (list.text($0), $0, start) }
        let values = take("=") ? readExpressions() : []
        pendingName = nil
        for (index, name) in names.enumerated() {
            var value = values.indices.contains(index) ? values[index] : []
            if let module = protectedModule, values.count == 1, index == 1 { value = [LuaExpression(.module(module))] }
            let types = index == 0 ? annotations.types + annotations.classes.map(\.name) : []
            let offset = bind(name, values: value, types: types)
            if let table = instanceTable(of: value) { tables[offset] = table }
            if index == 0 { attach(annotations, to: table(of: LuaExpression(.local(offset)))) }
            guard self.function == nil, index > 0 || function == nil, !isImport(value) else { continue }
            declare(
                list.text(name), at: list[name].range, as: isTable(value) ? .module : .variable, signature: sourceText(start..<position),
                documentation: index == 0 ? annotations.description : nil
            )
        }
        protectedModule = nil
    }

    private func isTable(_ values: [LuaExpression]) -> Bool {
        values.contains { if case .table = $0.base { $0.steps.isEmpty } else { false } }
    }

    /// Whether a variable only gives a module a name, which nobody searches for.
    private func isImport(_ values: [LuaExpression]) -> Bool {
        values.contains { if case .module = $0.base { true } else { false } }
    }

    /// The table whose methods an object has, for `setmetatable({}, Order)`. What is set on the object is found from them.
    func instanceTable(of values: [LuaExpression]) -> String? {
        values.lazy.compactMap { value in
            guard case .table(let offset) = value.base, value.steps.isEmpty, let metatable = facts.metatables["T\(offset)"]?.first else { return nil }
            // A metatable without a name has no methods of its own that anybody looks for.
            return self.table(of: metatable).flatMap { $0.hasPrefix("T") ? nil : $0 }
        }.first
    }

    /// A name for the function that comes next in `local name = function() … end`.
    var pendingName: (name: String, index: Int, start: Int)?
    /// The module in `pcall(require, "name")`, whose second result it is.
    var protectedModule: String?

    // MARK: - Assignments

    // Reading a value and what is done with it are apart, here and in the other readers that call each other. Each level
    // of nesting then takes little of the stack.
    private mutating func readAssignmentOrCall() {
        let start = position
        guard let first = readSuffixed(isTarget: true), isAt("=") || isAt(",") else { return }
        readAssignment(to: first, from: start)
    }

    private mutating func readAssignment(to first: Target, from start: Int) {
        var targets = [first]
        while take(",") {
            guard let next = readSuffixed(isTarget: true) else { break }
            targets.append(next)
        }
        guard take("=") else { return }
        // A name that is set and not declared here leads to where it is.
        defer { references += targets.compactMap(\.reference).filter { !declaredOffsets.contains($0.range.offset) } }
        let annotations = LuaAnnotations(documentation[start] ?? [])
        if targets.count == 1, isAt("function"), let owner = assignedName(first) {
            // `function` in `M.name = function() … end` is declared by its name.
            let body = readFunction(name: owner.name, at: first.last, start: start, comment: start, isDeclared: true, owner: owner)
            set(first, values: [LuaExpression(.function(body))], isFunction: true)
            return
        }
        let values = readExpressions()
        for (index, target) in targets.enumerated() {
            let value = values.indices.contains(index) ? values[index] : []
            set(target, values: value, isFunction: false)
            guard let owner = assignedName(target) else { continue }
            if index == 0, let key = target.expression.flatMap(table) { attach(annotations, to: key) }
            // Outside functions everything counts, and in them what becomes a field of a table that is known by name. A
            // table that comes from elsewhere has its fields declared there.
            guard function == nil || owner.path != nil, owner.path == nil || isMadeHere(target) else { continue }
            declare(
                owner.name, at: list[target.last].range, as: isTable(value) && owner.path == nil ? .module : owner.path == nil ? .variable : .property,
                in: owner.path, signature: sourceText(start..<position), documentation: index == 0 ? annotations.description : nil
            )
        }
    }

    /// What an assignment sets: a variable, or a field.
    struct Target {
        let expression: LuaExpression?
        /// The token with the last name.
        let last: Int
        /// The names as written, such as `M.items.count`, when there is nothing else in it.
        let names: [String]
        /// The use of the last name, which is left to the assignment that follows.
        var reference: SymbolReference?
    }

    /// The name that an assignment or a function statement declares, and the table it is in.
    ///
    /// - Returns: `nil` for a local variable, which is declared elsewhere.
    func assignedName(_ target: Target) -> (name: String, path: String?)? {
        guard let expression = target.expression, let name = target.names.last else { return nil }
        guard !expression.steps.isEmpty else {
            if case .global = expression.base { return (name, nil) }
            return nil
        }
        var path = Array(target.names.dropLast())
        guard path.count == expression.steps.count else { return nil }
        if case .local(let offset) = expression.base {
            // `self.total = 0` belongs to the table whose method this is.
            if let table = tables[offset] {
                guard let owner = tableName(table) else { return nil }
                path[0] = owner
            } else if !topLevel.contains(offset) {
                return nil
            }
        }
        return (name, path.joined(separator: "."))
    }

    /// Whether this file makes the table that a field is set on.
    private func isMadeHere(_ target: Target) -> Bool {
        guard case .local(let offset)? = target.expression?.base else { return true }
        if let expression = target.expression, expression.steps.count > 1 {
            // `Order.items.count = 0` needs an `Order.items = {}`.
            let inner = LuaExpression(expression.base, Array(expression.steps.dropLast(2)))
            guard let key = table(of: inner), case .member(let name) = expression.steps[expression.steps.count - 2] else { return false }
            let keys = [key] + (facts.bindings[offset]?.values ?? []).compactMap(table)
            return keys.contains { facts.members[$0]?.contains { $0.name == name && isTable($0.values) } == true }
        }
        guard tables[offset] == nil, let values = facts.bindings[offset]?.values else { return true }
        return values.isEmpty || isTable(values)
    }

    /// The written name of a table by its key.
    func tableName(_ key: String) -> String? {
        let parts = key.split(separator: ".", maxSplits: 1)
        guard let first = parts.first else { return nil }
        let rest = parts.count > 1 ? ".\(parts[1])" : ""
        if first.hasPrefix("G") { return first.dropFirst() + rest }
        guard first.hasPrefix("L"), let offset = Int(first.dropFirst()), topLevel.contains(offset) else { return nil }
        return facts.bindings[offset].map { $0.name + rest }
    }

    /// The variables of the file, and not of a block or function in it.
    private var topLevel: Set<Int> = []
    /// The tables of the annotated classes, by the offset of the annotation.
    var attached: [Int: String] = [:]

    mutating func set(_ target: Target, values: [LuaExpression], isFunction: Bool, isMethod: Bool = false) {
        guard let expression = target.expression, let last = expression.steps.last else {
            guard let expression = target.expression else { return }
            switch expression.base {
            case .local(let offset):
                facts.bindings[offset]?.values += values
                if let table = instanceTable(of: values) { tables[offset] = table }
            case .global(let name):
                addMember(name, at: target.last, to: "G", values: values, isFunction: isFunction, isMethod: false)
            default: break
            }
            return
        }
        guard case .member(let name) = last, let owner = table(of: LuaExpression(expression.base, Array(expression.steps.dropLast()))) else { return }
        addMember(name, at: target.last, to: owner, values: values, isFunction: isFunction, isMethod: isMethod)
    }

    private mutating func addMember(
        _ name: String, at index: Int, to table: String, values: [LuaExpression], isFunction: Bool, isMethod: Bool
    ) {
        let token = list[index]
        facts.members[table, default: []].append(LuaFileFacts.Member(
            name: name, range: token.kind == .string ? token.luaContentsRange : token.range, values: values, isFunction: isFunction, isMethod: isMethod
        ))
    }
}
