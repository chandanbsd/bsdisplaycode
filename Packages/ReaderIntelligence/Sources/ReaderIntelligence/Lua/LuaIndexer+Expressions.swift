import Foundation

// Functions, tables, calls and operators.
extension LuaIndexer {
    private static let operators: Set<String> = [
        "+", "-", "*", "/", "//", "^", "%", "&", "~", "|", ">>", "<<", "..", "<", "<=", ">", ">=", "==", "~=", "and", "or",
    ]
    private static let maxLiteralLength = 100

    // MARK: - Functions

    /// `function Order.items:add(item) … end`
    mutating func readFunctionStatement() {
        let start = position
        position += 1
        guard list.isIdentifier(position) else {
            _ = readFunction(name: nil, at: start, start: start, comment: start, isDeclared: false)
            return
        }
        var expression = nameExpression(position)
        refer(position, to: expression)
        var last = position
        var names = [list.text(position)]
        var isMethod = false
        position += 1
        while !isMethod, isAt(".") || isAt(":"), list.isIdentifier(position + 1) {
            isMethod = isAt(":")
            last = position + 1
            // What is in front of the last name is used, and the last one is declared.
            let isLast = isMethod || !(list.isAt(position + 2, ".") || list.isAt(position + 2, ":"))
            if !isLast { refer(to: list.text(last), at: list[last].range, as: .memberAccess, qualifier: expression.text) }
            expression = expression.adding(.member(list.text(last))) ?? expression
            names.append(list.text(last))
            position += 2
        }
        let target = Target(expression: expression, last: last, names: names)
        let owner = LuaExpression(expression.base, Array(expression.steps.dropLast()))
        let name = assignedName(target)
        let body = readFunction(
            name: names.last, at: last, start: start, comment: start, isDeclared: name != nil, owner: name, table: isMethod ? owner : nil
        )
        set(target, values: [LuaExpression(.function(body))], isFunction: true, isMethod: isMethod)
    }

    /// Reads parameters and body, from the opening parenthesis or from the word `function`, and returns the offset that
    /// the function is known by.
    ///
    /// - Parameters:
    ///   - index: The token of its name.
    ///   - comment: The token that its documentation stands above.
    ///   - table: What `self` is, for a method.
    mutating func readFunction(
        name: String?, at index: Int, start: Int, comment: Int, isDeclared: Bool, owner: (name: String, path: String?)? = nil,
        table: LuaExpression? = nil
    ) -> Int {
        let outer = function
        let offset = beginFunction(name: name, at: index, start: start, comment: comment, isDeclared: isDeclared, owner: owner, table: table)
        readBlock()
        take("end")
        functions.removeLast()
        scopes.removeLast()
        function = outer
        return offset
    }

    /// Reads the parameters of a function and declares it.
    private mutating func beginFunction(
        name: String?, at index: Int, start: Int, comment: Int, isDeclared: Bool, owner: (name: String, path: String?)?, table: LuaExpression?
    ) -> Int {
        take("function")
        let offset = list.offset(min(position, max(0, list.count - 1)))
        let annotations = LuaAnnotations(documentation[comment] ?? [])
        for type in annotations.returnTypes { facts.returnTypes[offset, default: []].append(type) }
        scopes.append([:])
        functions.append(offset)
        if let table {
            // `self` has no place of its own. It leads to the table that the method belongs to.
            let place = list[index].range
            facts.bindings[-place.offset - 1] = LuaFileFacts.Binding(
                name: "self", range: place, isParameter: true, values: [table], types: annotations.parameters["self"] ?? []
            )
            scopes[scopes.count - 1]["self"] = -place.offset - 1
            tables[-place.offset - 1] = self.table(of: table)
        }
        if take("(") {
            while !isAtEnd, !isAt(")") {
                if list.isIdentifier(position) {
                    bind(position, types: annotations.parameters[list.text(position)] ?? [], isParameter: true)
                }
                position += 1
                take(",")
            }
            take(")")
        }
        if isDeclared, let name {
            let path = owner?.path
            declare(
                name, at: list[index].range, as: table == nil ? .function : .method, in: path, signature: sourceText(start..<position),
                documentation: annotations.description
            )
            function = path.map { "\($0).\(name)" } ?? name
        } else if function == nil {
            // A function without a name still is not the file itself.
            function = name ?? "function"
        }
        return offset
    }

    // MARK: - Expressions

    mutating func readExpressions() -> [[LuaExpression]] {
        var values = [readExpression()]
        while take(",") { values.append(readExpression()) }
        return values
    }

    /// Reads an expression and returns what its value can be, or nothing for one that is computed.
    mutating func readExpression() -> [LuaExpression] {
        guard !stack.isLow else {
            skipDeepCode()
            return []
        }
        var values: [LuaExpression] = []
        var isComputed = false
        while true {
            while isAt("not") || isAt("-") || isAt("#") || isAt("~") {
                isComputed = true
                position += 1
            }
            let operand = readOperand()
            guard !isAtEnd, list.kind(position) == .punctuation || list.kind(position) == .keyword, Self.operators.contains(list.text(position)) else {
                return isComputed ? [] : values + operand
            }
            switch list.text(position) {
            case "or": values += operand
            // `a and b` is `b`, or something that is no use.
            case "and": break
            default: isComputed = true
            }
            position += 1
        }
    }

    private mutating func readOperand() -> [LuaExpression] {
        switch list.kind(position) {
        case .identifier?: return readSuffixed(isTarget: false)?.expression.map { [$0] } ?? []
        case .string?: return readSuffixed(isTarget: false)?.expression.map { [$0] } ?? []
        case .number?: position += 1
        case .keyword? where isAt("function"):
            let start = position
            let named = pendingName
            pendingName = nil
            return [LuaExpression(.function(readFunction(
                name: named?.name, at: named?.index ?? start, start: named?.start ?? start, comment: named?.start ?? start,
                isDeclared: named != nil && function == nil
            )))]
        case .keyword? where ["nil", "true", "false"].contains(list.text(position)): position += 1
        case .punctuation?:
            if isAt("{") { return [LuaExpression(.table(readTable()))] }
            if isAt("(") { return readSuffixed(isTarget: false)?.expression.map { [$0] } ?? [] }
            if isAt("...") { position += 1 }
        default: break
        }
        return []
    }

    // MARK: - Names with what follows

    func nameExpression(_ index: Int) -> LuaExpression {
        local(named: list.text(index)).map { LuaExpression(.local($0)) } ?? LuaExpression(.global(list.text(index)))
    }

    private mutating func refer(_ index: Int, to expression: LuaExpression, as kind: ReferenceKind = .identifier) {
        if case .local(let offset) = expression.base {
            refer(to: list.text(index), at: list[index].range, as: kind, qualifier: "\(Self.localPrefix)\(offset)")
        } else {
            refer(to: list.text(index), at: list[index].range, as: kind)
        }
    }

    private func isCall(_ index: Int) -> Bool {
        list.isAt(index, "(") || list.isAt(index, "{") || list.kind(index) == .string
    }

    /// A name with the members and calls after it, as far as it is read.
    private struct Suffixed {
        var expression: LuaExpression?
        var last: Int
        var names: [String] = []
        /// A reference that waits to know whether its name is assigned.
        var pending: SymbolReference?
    }

    /// Reads `name`, `(expression)` or a string with the members and calls after it.
    ///
    /// - Parameter isTarget: Whether an assignment can follow, so that the last name is set and not read.
    mutating func readSuffixed(isTarget: Bool) -> Target? {
        var value = Suffixed(last: position)
        if list.kind(position) == .string {
            // `("%d"):format(1)` needs its parentheses, so a string alone goes on with nothing.
            position += 1
            return Target(expression: LuaExpression(.string), last: value.last, names: [])
        }
        if take("(") {
            value.expression = readExpression().last
            take(")")
        } else if !startName(&value) {
            return nil
        }
        while !isAtEnd {
            if isAt(".") || isAt(":") {
                guard readMember(&value) else { break }
            } else if isAt("[") {
                if !readNamedIndex(&value) {
                    position += 1
                    _ = readExpression()
                    take("]")
                }
            } else if isCall(position) {
                // A parenthesis on a new line can start another statement, but Lua reads it as a call.
                usePending(&value)
                finishCall(&value, arguments: readArguments())
            } else {
                break
            }
        }
        if isTarget, isAt("=") || isAt(",") {
            return Target(expression: value.expression, last: value.last, names: value.names, reference: value.pending)
        }
        usePending(&value)
        return Target(expression: value.expression, last: value.last, names: value.names)
    }

    private mutating func usePending(_ value: inout Suffixed) {
        if let pending = value.pending { references.append(pending) }
        value.pending = nil
    }

    private func reference(_ name: String, _ range: SourceRange, _ kind: ReferenceKind, _ qualifier: String?) -> SymbolReference {
        SymbolReference(name: name, filePath: path, range: range, enclosingSymbol: function, kind: kind, qualifier: qualifier)
    }

    private mutating func startName(_ value: inout Suffixed) -> Bool {
        guard list.isIdentifier(position) else { return false }
        let name = nameExpression(position)
        let qualifier: String? = if case .local(let offset) = name.base { "\(Self.localPrefix)\(offset)" } else { nil }
        value.pending = reference(list.text(position), list[position].range, isCall(position + 1) ? .call : .identifier, qualifier)
        value.expression = name
        value.names = [list.text(position)]
        position += 1
        return true
    }

    /// Reads `.name` or `:name`. Returns `false` when what follows is no member, and the expression ends.
    private mutating func readMember(_ value: inout Suffixed) -> Bool {
        // A line that ends in a dot is unfinished, and the word on the next one starts a statement.
        guard list.isIdentifier(position + 1) else {
            position += 1
            return false
        }
        if isAt(":"), !isCall(position + 2) { return false }
        usePending(&value)
        value.last = position + 1
        let name = list.text(value.last)
        value.pending = reference(name, list[value.last].range, isCall(position + 2) ? .call : .memberAccess, value.expression?.text ?? "")
        value.expression = value.expression?.adding(.member(name))
        value.names.append(name)
        position += 2
        return true
    }

    /// Reads `["name"]`, which is the same as `.name`. Returns `false` for any other index, which has no name to follow.
    private mutating func readNamedIndex(_ value: inout Suffixed) -> Bool {
        usePending(&value)
        guard list.kind(position + 1) == .string, list.isAt(position + 2, "]") else {
            value.expression = nil
            value.names = []
            return false
        }
        value.last = position + 1
        let token = list[value.last]
        value.pending = value.expression.map { reference(token.luaStringContents, token.luaContentsRange, .memberAccess, $0.text) }
        value.expression = value.expression?.adding(.member(token.luaStringContents))
        value.names.append(token.luaStringContents)
        position += 3
        return true
    }

    // MARK: - Calls

    private typealias Argument = (range: Range<Int>, values: [LuaExpression])

    /// Reads `(value, …)`, or the one string or table that can stand without parentheses.
    private mutating func readArguments() -> [Argument] {
        var arguments: [Argument] = []
        let open = position
        guard take("(") else {
            if list.kind(open) == .string {
                position += 1
                return [(open..<position, [LuaExpression(.string)])]
            }
            let table = readTable()
            return [(open..<position, [LuaExpression(.table(table))])]
        }
        openBrackets.append(list.close(of: open, limit: list.count))
        defer { openBrackets.removeLast() }
        while !isAtEnd, !isAt(")") {
            let start = position
            let values = readExpression()
            arguments.append((start..<position, values))
            // An argument that cannot be read ends the call, so that the rest of the file is not taken for one.
            if !take(","), !isAt(")"), position == start { break }
        }
        take(")")
        return arguments
    }

    /// Records a call, and makes the value what it gives.
    private mutating func finishCall(_ value: inout Suffixed, arguments: [Argument]) {
        record(names: value.names, at: value.last, arguments: arguments)
        value.expression = result(of: value.expression, arguments: arguments)
        value.names = []
    }

    private mutating func result(of callee: LuaExpression?, arguments: [Argument]) -> LuaExpression? {
        func literal(_ index: Int) -> CodeToken? {
            guard arguments.indices.contains(index), arguments[index].range.count == 1 else { return nil }
            let token = list[arguments[index].range.lowerBound]
            return token.kind == .string ? token : nil
        }
        if case .global(let function)? = callee?.base, callee?.steps.isEmpty == true {
            switch function {
            case "require":
                if let token = literal(0) { return requireModule(token.luaStringContents, at: token) }
                // `require((...) .. ".name")` is relative to the module that says it.
                if let range = arguments.first?.range, let last = range.last, list.kind(last) == .string, list.isAt(last - 1, ".."),
                   range.dropLast(2).contains(where: { list.isAt($0, "...") }) {
                    return requireModule("..." + list[last].luaStringContents, at: list[last])
                }
            case "pcall", "xpcall":
                let isRequire = arguments.first?.values == [LuaExpression(.global("require"))]
                if isRequire, let token = literal(function == "pcall" ? 1 : 2) {
                    _ = requireModule(token.luaStringContents, at: token)
                    protectedModule = token.luaStringContents
                }
            case "dofile", "loadfile":
                if let token = literal(0) { refer(to: token.luaStringContents, at: token.luaContentsRange, as: .resourceLiteral) }
            case "setmetatable":
                return setMetatable(arguments.map(\.values))
            default: break
            }
        }
        return callee?.adding(.call)
    }

    private mutating func requireModule(_ name: String, at token: CodeToken) -> LuaExpression {
        imports.insert(name)
        refer(to: name, at: token.luaContentsRange, as: .importModule)
        return LuaExpression(.module(name))
    }

    /// `setmetatable(object, metatable)` gives back the object.
    private mutating func setMetatable(_ arguments: [[LuaExpression]]) -> LuaExpression? {
        guard let object = arguments.first?.last, arguments.count > 1 else { return arguments.first?.first }
        if let key = table(of: object) {
            facts.metatables[key, default: []] += arguments[1]
            // `setmetatable({ id = id }, Order)` gives the methods of `Order` an `id`.
            if key.hasPrefix("T"), let members = facts.members[key], let owner = arguments[1].first.flatMap(table), !owner.hasPrefix("T") {
                facts.members[owner, default: []] += members
            }
            // What is set on an object of a class is found from the methods of the class.
            if case .local(let offset) = object.base, object.steps.isEmpty, function != nil, tables[offset] == nil,
               let owner = arguments[1].first.flatMap(table), !owner.hasPrefix("T") {
                tables[offset] = owner
            }
        }
        return object
    }

    /// Records a call with an argument that a framework rule can read.
    private mutating func record(names: [String], at index: Int, arguments: [Argument]) {
        guard !names.isEmpty else { return }
        let readable = arguments.enumerated().compactMap { position, argument -> CallArgument? in
            let last = argument.range.upperBound - 1
            guard !argument.range.isEmpty else { return nil }
            let token = list[last]
            if argument.range.count == 1, token.kind == .string, token.range.length <= Self.maxLiteralLength, !token.luaStringContents.isEmpty {
                return CallArgument(index: position, label: nil, kind: .string, value: token.luaStringContents, range: token.range)
            }
            guard token.kind == .identifier, argument.values.first?.steps.contains(.call) == false else { return nil }
            return CallArgument(
                index: position, label: nil, kind: .name, value: sourceText(argument.range), range: token.range, segments: [token.range]
            )
        }
        guard readable.contains(where: { $0.kind == .string }) else { return }
        facts.callSites.append(CallSite(
            callee: names.joined(separator: "."), calleeRange: list[index].range, scope: function ?? "", arguments: readable,
            argumentCount: arguments.count
        ))
    }

    // MARK: - Tables

    /// Reads `{name = value, ["name"] = value, value}` and returns the offset that the table is known by.
    mutating func readTable() -> Int {
        let start = position
        let offset = list.offset(start)
        let key = "T\(offset)"
        openBrackets.append(list.close(of: start, limit: list.count))
        defer { openBrackets.removeLast() }
        position += 1
        while !isAtEnd, !isAt("}") {
            let field = position
            guard !stack.isLow else {
                skipDeepCode()
                break
            }
            if list.isIdentifier(position), list.isAt(position + 1, "=") {
                position += 2
                readField(list.text(field), at: field, in: key, tableStart: start)
            } else if isAt("["), list.kind(position + 1) == .string, list.isAt(position + 2, "]"), list.isAt(position + 3, "=") {
                position += 4
                readField(list[field + 1].luaStringContents, at: field + 1, in: key, tableStart: start)
            } else if take("[") {
                _ = readExpression()
                take("]")
                take("=")
                _ = readExpression()
            } else {
                _ = readExpression()
            }
            if !take(","), !take(";"), position == field { position += 1 }
        }
        take("}")
        return offset
    }

    private mutating func readField(_ name: String, at index: Int, in table: String, tableStart: Int) {
        // The table of a variable of the file is known by the variable: `local M = { name = function() end }`.
        let isDeclared = function == nil && list.isAt(tableStart - 1, "=") && list.isIdentifier(tableStart - 2)
            && (list.isAt(tableStart - 3, "local") || tableStart == 2 || list[tableStart - 2].range.line != list[max(0, tableStart - 3)].range.line)
        let owner = isDeclared ? list.text(tableStart - 2) : nil
        let isFunction = isAt("function")
        let start = index
        let values: [LuaExpression] = if isFunction {
            [LuaExpression(.function(readFunction(
                name: name, at: index, start: start, comment: index, isDeclared: isDeclared, owner: owner.map { (name, $0) }
            )))]
        } else {
            readExpression()
        }
        let token = list[index]
        let range = token.kind == .string ? token.luaContentsRange : token.range
        facts.members[table, default: []].append(LuaFileFacts.Member(
            name: name, range: range, values: values, isFunction: isFunction, isMethod: false
        ))
        if isDeclared, !isFunction { declare(name, at: range, as: .property, in: owner, signature: sourceText(start..<position)) }
    }
}
