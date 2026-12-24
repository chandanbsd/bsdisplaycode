import Foundation

// What `defmodule`, `def` and their like declare, and what `alias`, `import` and `use` bring in.
extension ElixirIndexer {
    /// Reads a definition. Returns `false` for a use of the word that declares nothing.
    mutating func readDefinition(_ range: Range<Int>) -> Bool {
        let keyword = list.text(range.lowerBound)
        // `defmodule(Name) do` and calls such as `def(name)` are read as ordinary calls.
        guard !list.hasArguments(range.lowerBound) else { return false }
        let head = range.lowerBound + 1..<range.upperBound
        switch keyword {
        case "defmodule", "defprotocol": return readModule(head, statement: range, isProtocol: keyword == "defprotocol")
        case "defimpl": return readImplementation(head, statement: range)
        case "defstruct", "defexception": return readFields(head)
        default: return readFunction(head, statement: range, keyword: keyword)
        }
    }

    /// The contents of the statement's `do` block, or of its `do:` value.
    private func body(of range: Range<Int>) -> (head: Range<Int>, body: Range<Int>) {
        if let start = list.firstIndex(in: range, where: { list.isAt($0, "do") }) {
            return (range.lowerBound..<start, start + 1..<max(start + 1, list.close(of: start, limit: range.upperBound)))
        }
        if let start = list.firstIndex(in: range, where: { list.kind($0) == .key && list.text($0) == "do" }) {
            let hasComma = start > range.lowerBound && list.isAt(start - 1, ",")
            return (range.lowerBound..<(hasComma ? start - 1 : start), start + 1..<range.upperBound)
        }
        return (range, range.upperBound..<range.upperBound)
    }

    // MARK: - Modules

    private mutating func readModule(_ range: Range<Int>, statement: Range<Int>, isProtocol: Bool) -> Bool {
        guard list.kind(range.lowerBound) == .alias else { return false }
        let (head, body) = body(of: range)
        let written = list.text(range.lowerBound)
        let isTop = module.isEmpty || written.hasPrefix("Elixir.")
        let name = isTop ? written : "\(module).\(written)"
        documentation = moduleDocumentation(in: body)
        declare(
            ElixirNames.lastPart(of: name), qualifiedName: name, as: isProtocol ? .protocol : .module, at: range.lowerBound,
            signature: statement.lowerBound..<head.upperBound, conformances: behaviours(in: body)
        )
        // The module around it knows it by its first part, and so does its own body.
        if !isTop {
            let first = String(written.prefix { $0 != "." })
            aliases[first] = "\(module).\(first)"
        }
        readModuleBody(body, name: name)
        return true
    }

    private mutating func readModuleBody(_ body: Range<Int>, name: String) {
        let outer = (module, function, documentation)
        (module, function, documentation) = (name, nil, nil)
        defer { (module, function, documentation) = outer }
        facts.modules.append(ElixirFileFacts.Module(
            name: name, start: list.offset(body.lowerBound), end: max(list.offset(body.lowerBound), list.offset(body.upperBound))
        ))
        readBlock(body)
    }

    /// `defimpl Protocol, for: Type do`, or without a type for the module that it stands in.
    private mutating func readImplementation(_ range: Range<Int>, statement: Range<Int>) -> Bool {
        guard list.kind(range.lowerBound) == .alias else { return false }
        let (head, body) = body(of: range)
        let implemented = expand(list.text(range.lowerBound))
        let target = list.firstIndex(in: head) { list.kind($0) == .key && list.text($0) == "for" }.flatMap { key in
            (key + 1..<head.upperBound).first { list.kind($0) == .alias }
        }
        let type = target.map { expand(list.text($0)) } ?? (module.isEmpty ? "Any" : module)
        let name = "\(implemented).\(type)"
        for index in head where list.kind(index) == .alias { referToModule(at: index) }
        declare(
            ElixirNames.lastPart(of: name), qualifiedName: name, as: .extension, at: range.lowerBound,
            signature: statement.lowerBound..<head.upperBound, conformances: [implemented]
        )
        readModuleBody(body, name: name)
        return true
    }

    /// The text of the module's own `@moduledoc`.
    private func moduleDocumentation(in body: Range<Int>) -> String? {
        let index = list.firstIndex(in: body) { list.kind($0) == .attribute && list.text($0) == "@moduledoc" }
        return index.flatMap { list.kind($0 + 1) == .string ? list[$0 + 1].documentation : nil }
    }

    /// The modules that a module states it behaves as, with `@behaviour` or `use`.
    private func behaviours(in body: Range<Int>) -> [String] {
        list.statements(body).compactMap { statement in
            let first = list[statement.lowerBound]
            let isStated = first.text == "@behaviour" || (first.text == "use" && first.kind == .identifier)
            return isStated && list.kind(statement.lowerBound + 1) == .alias ? expand(list.text(statement.lowerBound + 1)) : nil
        }
    }

    /// `defstruct [:id, total: 0]`
    private mutating func readFields(_ range: Range<Int>) -> Bool {
        guard !module.isEmpty else { return false }
        for index in range {
            let isField = list.kind(index) == .key || list.kind(index) == .atom
            // Only names at the top of the list are fields, and not what is in their values.
            guard isField, depth(of: index, in: range) <= 1, !(list.kind(index) == .atom && list.kind(index - 1) == .key) else { continue }
            declare(list.text(index), as: .property, at: index, signature: range)
        }
        readExpression(range)
        return true
    }

    private func depth(of index: Int, in range: Range<Int>) -> Int {
        range.prefix { $0 < index }.reduce(0) { depth, position in
            list.isOpening(position) && list.close(of: position, limit: range.upperBound) > index ? depth + 1 : depth
        }
    }

    // MARK: - Functions

    private mutating func readFunction(_ range: Range<Int>, statement: Range<Int>, keyword: String) -> Bool {
        let (head, body) = body(of: range)
        let index = range.lowerBound
        let isNamed = list.kind(index) == .identifier && list.text(index) != "unquote"
        let guardIndex = list.firstIndex(in: head) { list.isAt($0, "when") } ?? head.upperBound
        let parameters = list.hasArguments(index) ? index + 2..<list.close(of: index + 1, limit: guardIndex) : guardIndex..<guardIndex
        let afterParameters = parameters.isEmpty && !list.hasArguments(index) ? index + 1 : parameters.upperBound + 1
        // `def a <> b` defines an operator, and `def unquote(name)()` a name that is not written down.
        let isPlain = isNamed && (afterParameters >= guardIndex || keyword == "defdelegate" && list.isAt(afterParameters, ","))

        let outer = (function, blockEnd)
        // The branches of an `if` can each define the same function.
        let block = blockEnd
        blockEnd = min(blockEnd, list.offset(range.upperBound))
        defer { (function, blockEnd) = outer }
        if !isNamed, list.hasArguments(index), quotedIn == nil {
            // `def unquote(name)(value)`
            let open = list.close(of: index + 1, limit: range.upperBound) + 1
            let arguments = list.isAt(open, "(") ? list.arguments(open + 1..<max(open + 1, list.close(of: open, limit: range.upperBound))) : []
            let defaults = arguments.count { part in list.firstIndex(in: part) { list.isAt($0, "\\\\") } != nil }
            facts.generated[list.offset(index)] = [arguments.count - defaults, arguments.count]
        }
        guard isPlain else {
            for part in list.arguments(head) { readPattern(part) }
            readBlock(body)
            return true
        }

        let arguments = list.arguments(parameters)
        let defaults = arguments.count { part in list.firstIndex(in: part) { list.isAt($0, "\\\\") } != nil }
        let name = list.text(index)
        let qualified = "\(module).\(name)/\(arguments.count)"
        let isMacro = keyword.hasPrefix("defmacro") || keyword.hasPrefix("defguard")
        if knownFunctions.insert("\(qualified) \(block)").inserted {
            let isPrivate = ["defp", "defmacrop", "defguardp"].contains(keyword)
            facts.arities[list.offset(index)] = [arguments.count - defaults, arguments.count]
            declare(
                name, qualifiedName: qualified, as: isMacro ? .macro : .function, at: index,
                signature: statement.lowerBound..<(keyword.hasPrefix("defguard") || keyword == "defdelegate" ? range.upperBound : head.upperBound),
                modifiers: isPrivate ? [Self.privateModifier] : []
            )
        }
        documentation = nil
        function = qualified
        recordHead(name, at: index, arguments: arguments)
        boundNames = []
        for argument in arguments { readPattern(argument) }
        if guardIndex < head.upperBound { readExpression(guardIndex + 1..<head.upperBound) }
        if keyword == "defdelegate", afterParameters < range.upperBound {
            for option in list.arguments(afterParameters + 1..<range.upperBound) { readExpression(option) }
        }
        // A macro's body and `quote` in a function can hold what `use` brings along, also when nobody asks for the rest.
        if readsBodies || isMacro || body.contains(where: { list.text($0) == "quote" }) { readSections(body) }
        return true
    }

    /// The body of a function can be followed by `rescue`, `catch`, `else` and `after`.
    mutating func readSections(_ range: Range<Int>, matches: Bool = true) {
        var start = range.lowerBound
        while start <= range.upperBound {
            let end = list.firstIndex(in: start..<range.upperBound) { index in
                ["after", "catch", "else", "rescue"].contains { list.isAt(index, $0) }
            } ?? range.upperBound
            readBlock(start..<end, matches: matches)
            start = end + 1
        }
    }

    /// A clause that waits for one message or event, such as `def handle_event("save", params, socket)`, is recorded like a
    /// call, so that a rule can lead to it from where the event is sent.
    private mutating func recordHead(_ name: String, at index: Int, arguments: [Range<Int>]) {
        guard readsBodies, quotedIn == nil, let first = arguments.first, let literal = literal(in: first) else { return }
        facts.callSites.append(CallSite(
            callee: "def:\(name)", calleeRange: list[index].range, scope: module,
            arguments: [CallArgument(index: 0, label: nil, kind: .string, value: literal.value, range: literal.range)],
            argumentCount: arguments.count
        ))
    }

    // MARK: - Directives

    /// Reads `alias`, `import`, `require` and `use`. Returns `false` for a use of the word that is no directive.
    mutating func readDirective(_ range: Range<Int>) -> Bool {
        let keyword = list.text(range.lowerBound)
        let index = range.lowerBound + 1
        guard list.kind(index) == .alias || list.text(index) == "__MODULE__" else { return false }
        var prefix = list.kind(index) == .alias ? nil : module
        var names = [index]
        var options = index + 1..<range.upperBound
        if list.isAt(index + 1, "."), list.isAt(index + 2, "{") {
            // `alias MyApp.{Order, Item}`
            let end = list.close(of: index + 2, limit: range.upperBound)
            prefix = prefix ?? referToModule(at: index, as: .importModule)
            names = (index + 3..<max(index + 3, end)).filter { list.kind($0) == .alias }
            options = min(end + 1, range.upperBound)..<range.upperBound
        } else if prefix != nil, list.isAt(index + 1, "."), list.kind(index + 2) == .alias {
            names = [index + 2]
            options = index + 3..<range.upperBound
        }
        for name in names {
            let full = list.text(name) == "__MODULE__" ? module : referToModule(at: name, under: prefix, as: .importModule)
            readDirective(keyword, module: full, options: options, from: list.offset(range.upperBound))
        }
        for option in list.arguments(options) { readExpression(option) }
        return true
    }

    private mutating func readDirective(_ keyword: String, module target: String, options: Range<Int>, from start: Int) {
        func option(_ name: String) -> Int? {
            list.firstIndex(in: options) { list.kind($0) == .key && list.text($0) == name }.map { $0 + 1 }
        }
        /// The names in `[get: 2, put: 3]`.
        func functions(_ name: String) -> [String]? {
            option(name).flatMap { start in
                guard list.isAt(start, "[") else { return nil }
                return (start..<list.close(of: start, limit: options.upperBound)).filter { list.kind($0) == .key }.map(list.text)
            }
        }
        var short: String?
        if keyword == "alias" || (keyword == "require" && option("as") != nil) {
            let name = option("as").map(list.text) ?? ElixirNames.lastPart(of: target)
            short = name
            if quotedIn == nil { aliases[name] = target }
        } else if keyword == "require" {
            return
        }
        let isNamed = options.count > 1 && [.atom, .key].contains(list.kind(options.lowerBound + 1))
        let argument = isNamed ? list.text(options.lowerBound + 1) : nil
        facts.directives.append(ElixirFileFacts.Directive(
            kind: short != nil ? .alias : keyword == "use" ? .use : .import, module: target, name: short, only: functions("only"),
            except: functions("except"), argument: keyword == "use" ? argument : nil, visibleFrom: start, visibleTo: blockEnd, quotedIn: quotedIn
        ))
    }
}
