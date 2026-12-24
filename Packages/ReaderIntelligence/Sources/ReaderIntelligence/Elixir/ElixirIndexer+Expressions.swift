import Foundation

// Calls, variables and the patterns that bind them.
extension ElixirIndexer {
    // MARK: - Expressions

    mutating func readExpression(_ range: Range<Int>) {
        guard !stack.isLow else { return }
        var range = list.trimmed(range)
        while !range.isEmpty, list.kind(range.lowerBound) == .key { range = range.lowerBound + 1..<range.upperBound }
        guard !range.isEmpty else { return }
        if isOpenCall(range.lowerBound, in: range) {
            readOpenCall(range.lowerBound, name: range.lowerBound, receiver: nil, in: range)
            return
        }
        if let match = list.firstIndex(in: range, where: { list.isAt($0, "=") || list.isAt($0, "<-") }) {
            let (left, right) = (range.lowerBound..<match, match + 1..<range.upperBound)
            let type = left.count == 1 ? structure(in: right) : nil
            // The value cannot use the names that it gives.
            boundNames = []
            readPattern(left, from: list.offset(range.upperBound), type: type)
            readExpression(right)
            return
        }
        readOperands(range)
    }

    /// The module in `%Order{…}`, when that is all there is.
    private func structure(in range: Range<Int>) -> String? {
        let start = range.lowerBound
        guard list.isAt(start, "%"), list.kind(start + 1) == .alias || list.text(start + 1) == "__MODULE__", list.isAt(start + 2, "{"),
              list.close(of: start + 2, limit: range.upperBound) + 1 == range.upperBound else { return nil }
        return expand(list.text(start + 1))
    }

    private mutating func readOperands(_ range: Range<Int>) {
        var index = range.lowerBound
        while index < range.upperBound {
            switch list.kind(index) {
            case .identifier?:
                index = readName(index, in: range)
            case .alias?:
                let module = referToModule(at: index)
                index = readMember(of: module, at: index + 1, start: index, in: range) ?? index + 1
            case .atom? where list.isAt(index + 1, ".") && !list[index + 1].hasSpaceBefore:
                index = readMember(of: ":" + list.text(index), at: index + 1, start: index, in: range) ?? index + 1
            case .attribute?:
                let isAssign = isInTemplate(index)
                let name = isAssign ? String(list.text(index).dropFirst()) : list.text(index)
                refer(
                    to: name, at: list[index].range, as: .identifier, qualifier: isAssign ? Self.assignQualifier : Self.attributeQualifier
                )
                index = readMember(of: Self.unknownReceiver, at: index + 1, start: index, in: range) ?? index + 1
            case .component?:
                // `<Layouts.app>` has its module before it.
                if !list.isAt(index - 1, ".") { refer(to: list.text(index), at: list[index].range, as: .call, arity: 1) }
                index += 1
            case .tagAttribute?:
                index = readTagAttribute(index, in: range)
            case .keyword? where list.isAt(index, "fn"):
                let end = list.close(of: index, limit: range.upperBound)
                readBlock(index + 1..<max(index + 1, end))
                index = end + 1
            case .punctuation?, .keyword?:
                index = readPunctuation(index, in: range)
                // `(order).total` and `form[:name].value`
                if list.isAt(index - 1, ")") || list.isAt(index - 1, "]") {
                    index = readMember(of: Self.unknownReceiver, at: index, start: index, in: range) ?? index
                }
            case .number? where list.isAt(index - 1, "&"):
                // `&1.total`
                index = readMember(of: Self.unknownReceiver, at: index + 1, start: index, in: range) ?? index + 1
            default:
                index += 1
            }
        }
    }

    private mutating func readPunctuation(_ index: Int, in range: Range<Int>) -> Int {
        if list.isAt(index, "%") { return readStructure(index, in: range, isPattern: false) }
        if list.isAt(index, "&"), let end = readCapture(index, in: range) { return end }
        guard list.isOpening(index) else { return index + 1 }
        let end = list.close(of: index, limit: range.upperBound)
        let inner = index + 1..<max(index + 1, end)
        if ["(", "#{", "do"].contains(list.text(index)) {
            readSections(inner)
        } else {
            for part in arguments(inner) { readExpression(part) }
        }
        return end + 1
    }

    // MARK: - Names and calls

    /// The arguments in a range. A call without parentheses among them takes all that follow, as in
    /// `inspect(if paid, do: 1, else: 2)`.
    private func arguments(_ range: Range<Int>) -> [Range<Int>] {
        let parts = list.arguments(range)
        guard let open = parts.firstIndex(where: { isOpenCall($0.lowerBound, in: range) }) else { return parts }
        return parts[..<open] + [parts[open].lowerBound..<list.trimmed(range).upperBound]
    }

    /// Reads a name with what belongs to it, and returns the index after that.
    private mutating func readName(_ index: Int, in range: Range<Int>) -> Int {
        let name = list.text(index)
        if name == "__MODULE__" {
            if list.isAt(index + 1, "."), list.kind(index + 2) == .alias, index + 2 < range.upperBound {
                let inner = referToModule(at: index + 2, under: module)
                return readMember(of: inner, at: index + 3, start: index, in: range) ?? index + 3
            }
            return readMember(of: module, at: index + 1, start: index, in: range) ?? index + 1
        }
        if isOpenCall(index, in: range) {
            readOpenCall(index, name: index, receiver: nil, in: range)
            return range.upperBound
        }
        if list.hasArguments(index) { return readCall(name: index, start: index, receiver: nil, in: range) }
        if isPiped(index) {
            refer(to: name, at: list[index].range, as: .call, arity: 1)
        } else if !name.hasPrefix("__"), name != "_" {
            refer(to: name, at: list[index].range, as: .identifier)
        }
        return readMember(of: name, at: index + 1, start: index, in: range) ?? index + 1
    }

    /// Reads `.name` after a value, or returns `nil` when there is none.
    ///
    /// - Parameters:
    ///   - receiver: A module's full name, a variable, or `unknownReceiver`.
    ///   - start: Where the whole expression starts, which a pipe stands in front of.
    private mutating func readMember(of receiver: String, at dot: Int, start: Int, in range: Range<Int>) -> Int? {
        guard dot + 1 < range.upperBound, list.isAt(dot, "."), !list[dot + 1].hasSpaceBefore else { return nil }
        let name = dot + 1
        // `fun.(argument)` calls a value.
        if list.isAt(name, "(") { return name }
        guard list.kind(name) == .identifier || list.kind(name) == .component else { return nil }
        let isModule = receiver.first?.isUppercase == true || ElixirNames.isErlang(receiver)
        if list.kind(name) == .component {
            refer(to: list.text(name), at: list[name].range, as: .call, qualifier: receiver, arity: 1)
            return name + 1
        }
        if list.hasArguments(name) { return readCall(name: name, start: start, receiver: receiver, in: range) }
        if isModule, isOpenCall(name, in: range) {
            readOpenCall(start, name: name, receiver: receiver, in: range)
            return range.upperBound
        }
        refer(
            to: list.text(name), at: list[name].range, as: isModule ? .call : .memberAccess, qualifier: receiver,
            arity: isModule ? (isPiped(start) ? 1 : 0) : nil
        )
        return readMember(of: Self.unknownReceiver, at: name + 1, start: start, in: range) ?? name + 1
    }

    /// Reads `name(arguments)`, a block after it, and members of what it gives.
    private mutating func readCall(name: Int, start: Int, receiver: String?, in range: Range<Int>) -> Int {
        let end = list.close(of: name + 1, limit: range.upperBound)
        let arguments = arguments(name + 2..<max(name + 2, end))
        let hasBlock = list.isAt(end + 1, "do") && end + 1 < range.upperBound
        finishCall(name: name, start: start, receiver: receiver, arguments: arguments, block: hasBlock ? end + 1 : nil, in: range)
        guard hasBlock else {
            return readMember(of: Self.unknownReceiver, at: end + 1, start: start, in: range) ?? end + 1
        }
        return list.close(of: end + 1, limit: range.upperBound) + 1
    }

    /// Whether the name at `index` is called without parentheses: an argument or a block follows on the line.
    private func isOpenCall(_ index: Int, in range: Range<Int>) -> Bool {
        guard list.kind(index) == .identifier, index + 1 < range.upperBound, list[index + 1].hasSpaceBefore else { return false }
        return list.isAt(index + 1, "do") || startsArgument(index + 1)
    }

    /// Whether the token starts a value, and does not go on with the one before it.
    func startsArgument(_ index: Int) -> Bool {
        switch list.kind(index) {
        case .identifier?, .alias?, .atom?, .key?, .attribute?, .string?, .stringPart?, .number?: return true
        case .keyword?: return ["fn", "nil", "true", "false"].contains(list.text(index)) || (list.isAt(index, "not") && !list.isAt(index + 1, "in"))
        case .punctuation?:
            if ["(", "[", "{", "<<", "%", "!", "^", "..."].contains(list.text(index)) { return true }
            // `f -1` and `f &g/1`, but not `a - 1` and `a && b`.
            return ["-", "+", "&", ":"].contains(list.text(index)) && index + 1 < list.count && !list[index + 1].hasSpaceBefore
        default: return false
        }
    }

    private mutating func readOpenCall(_ start: Int, name: Int, receiver: String?, in range: Range<Int>) {
        let block = list.firstIndex(in: name + 1..<range.upperBound) { list.isAt($0, "do") }
        let arguments = arguments(name + 1..<(block ?? range.upperBound))
        finishCall(name: name, start: start, receiver: receiver, arguments: arguments, block: block, in: range)
        // What follows the block goes on with its value: `end |> save()`.
        if let block {
            let end = list.close(of: block, limit: range.upperBound) + 1
            if end < range.upperBound { readOperands(end..<range.upperBound) }
        }
    }

    private func isPiped(_ start: Int) -> Bool { list.isAt(start - 1, "|>") }

    private mutating func finishCall(
        name index: Int, start: Int, receiver: String?, arguments: [Range<Int>], block: Int?, in range: Range<Int>
    ) {
        let name = list.text(index)
        // `value |> shell().info()` gives the value to the last call.
        let last = list.hasArguments(index) ? list.close(of: index + 1, limit: range.upperBound) : index
        let isPiped = isPiped(start) && !(last > index && last + 1 < range.upperBound && list.isAt(last + 1, "."))
        let positional = arguments.count { list.kind($0.lowerBound) != .key }
        // All keyword arguments together are one list.
        let arity = positional + (positional < arguments.count ? 1 : 0) + (isPiped ? 1 : 0) + (block == nil ? 0 : 1)
        let isMember = receiver.map { $0.first?.isUppercase != true && !ElixirNames.isErlang($0) } ?? false
        refer(to: name, at: list[index].range, as: .call, qualifier: isMember ? Self.unknownReceiver : receiver, arity: arity)
        recordCall(name: index, receiver: receiver, arguments: arguments, block: block, isPiped: isPiped, limit: range.upperBound)

        let outer = (blockEnd, isInSchema, quotedIn, documentation)
        defer { (blockEnd, isInSchema, quotedIn, documentation) = outer }
        if receiver == nil {
            // What `for` and `with` bind ends with them.
            if name == "for" || name == "with" {
                blockEnd = min(blockEnd, list.offset(block.map { list.close(of: $0, limit: range.upperBound) } ?? range.upperBound))
            }
            if ElixirNames.queryMacros.contains(name), let last = arguments.last {
                blockEnd = min(blockEnd, list.offset(last.upperBound))
                bindQueryNames(in: arguments)
            }
            if name == "unquote", let quotedIn, let call = arguments.first, list.kind(call.lowerBound) == .identifier {
                facts.quotedCalls[quotedIn, default: []].append(list.text(call.lowerBound))
            }
            declareByMacro(name, at: index, arguments: arguments, block: block)
        }
        for (position, argument) in arguments.enumerated() {
            let isContext = block != nil && position == arguments.count - 1 && ElixirNames.contextMacros.contains(name)
                && list.kind(argument.lowerBound) != .string
            let isMatch = position == 0 && ElixirNames.matchMacros.contains(name)
            if receiver == nil, isContext || isMatch {
                boundNames = []
                readPattern(argument)
            } else {
                readExpression(argument)
            }
        }
        guard let block else { return }
        if name == "quote" { quotedIn = function ?? module }
        if ElixirNames.schemas.contains(name) { isInSchema = true }
        let end = list.close(of: block, limit: range.upperBound)
        readSections(block + 1..<max(block + 1, end), matches: name != "cond")
    }

    /// `&total/1`, `&Orders.total/2`. Other captures, such as `&(&1 + 1)`, are read like any expression.
    private mutating func readCapture(_ index: Int, in range: Range<Int>) -> Int? {
        var name = index + 1
        var receiver: String?
        if list.kind(name) == .alias, list.isAt(name + 1, ".") {
            receiver = referToModule(at: name)
            name += 2
        } else if list.kind(name) == .atom, list.isAt(name + 1, ".") {
            receiver = ":" + list.text(name)
            name += 2
        } else if list.text(name) == "__MODULE__", list.isAt(name + 1, ".") {
            receiver = module
            name += 2
        }
        guard name + 2 < range.upperBound, list.kind(name) == .identifier, list.isAt(name + 1, "/"), list.kind(name + 2) == .number,
              let arity = Int(list.text(name + 2)) else { return nil }
        refer(to: list.text(name), at: list[name].range, as: .call, qualifier: receiver, arity: arity)
        return name + 3
    }

    /// `%Order{total: 1}`, `%{map | key: value}`
    private mutating func readStructure(_ index: Int, in range: Range<Int>, isPattern: Bool) -> Int {
        var open = index + 1
        var name: String?
        if list.kind(open) == .alias {
            name = referToModule(at: open)
            open += 1
        } else if list.text(open) == "__MODULE__" {
            name = module
            open += 1
        }
        guard list.isAt(open, "{"), open < range.upperBound else { return max(open, index + 1) }
        let end = list.close(of: open, limit: range.upperBound)
        if let name {
            for part in list.arguments(open + 1..<max(open + 1, end)) {
                let bar = list.firstIndex(in: part) { list.isAt($0, "|") }
                let key = bar.map { $0 + 1 } ?? part.lowerBound
                guard list.kind(key) == .key else { continue }
                refer(to: list.text(key), at: list[key].range, as: .memberAccess, qualifier: Self.structPrefix + name)
            }
        }
        // The braces of a pattern are read by the caller.
        if isPattern { return open }
        for part in list.arguments(open + 1..<max(open + 1, end)) { readExpression(part) }
        return end + 1
    }

    // MARK: - Patterns

    /// Binds the names in a pattern.
    ///
    /// - Parameters:
    ///   - start: Where the names can be used from. By default from where they stand.
    ///   - type: The struct that the value is known to be.
    mutating func readPattern(_ range: Range<Int>, from start: Int? = nil, type: String? = nil) {
        guard !stack.isLow else { return }
        var range = list.trimmed(range)
        while !range.isEmpty, list.kind(range.lowerBound) == .key { range = range.lowerBound + 1..<range.upperBound }
        let equals = list.firstIndex(in: range) { list.isAt($0, "=") }
        if let equals {
            // `%Order{} = order` says what `order` is.
            let sides = [range.lowerBound..<equals, equals + 1..<range.upperBound]
            let type = sides.lazy.compactMap(structure).first
            for side in sides { readPattern(side, from: start, type: side.count == 1 ? type : nil) }
            return
        }
        // `<<size::8, rest::binary-size(size)>>` uses a name before the match is over.
        let isBinary = start != nil && range.contains { list.isAt($0, "<<") }
        var index = range.lowerBound
        while index < range.upperBound {
            switch list.kind(index) {
            case .identifier?:
                let name = list.text(index)
                if list.hasArguments(index) {
                    let arity = list.arguments(index + 2..<max(index + 2, list.close(of: index + 1, limit: range.upperBound))).count
                    refer(to: name, at: list[index].range, as: .call, arity: arity)
                } else if !name.hasPrefix("__"), name != "_", !list.isAt(index - 1, ".") {
                    if boundNames.insert(name).inserted {
                        bind(index, from: start, type: type)
                        if isBinary { bind(index, to: list.offset(range.upperBound)) }
                    } else {
                        refer(to: name, at: list[index].range, as: .identifier)
                    }
                }
                index += 1
            case .alias?:
                // `Status.active()` in a pattern is a macro.
                let module = referToModule(at: index)
                index = readMember(of: module, at: index + 1, start: index, in: range) ?? index + 1
            case .attribute?:
                refer(to: list.text(index), at: list[index].range, as: .identifier, qualifier: Self.attributeQualifier)
                index += 1
            case .punctuation?:
                index = readPatternPunctuation(index, in: range, start: start)
            default:
                index += 1
            }
        }
    }

    private mutating func readPatternPunctuation(_ index: Int, in range: Range<Int>, start: Int?) -> Int {
        switch list.text(index) {
        case "%":
            return readStructure(index, in: range, isPattern: true)
        case "^":
            // `^name` compares with a value that is already there.
            guard list.kind(index + 1) == .identifier else { return index + 1 }
            refer(to: list.text(index + 1), at: list[index + 1].range, as: .identifier)
            return index + 2
        case "\\\\":
            let end = list.firstIndex(in: index + 1..<range.upperBound) { list.isAt($0, ",") } ?? range.upperBound
            readExpression(index + 1..<end)
            return end
        case "::":
            // `<<size::binary-size(length)>>` ends with a type, in which only what is in parentheses is a value.
            var position = index + 1
            while position < range.upperBound, !list.isAt(position, ","), !list.isAt(position, ">>") {
                if list.isAt(position, "(") {
                    let end = list.close(of: position, limit: range.upperBound)
                    readExpression(position + 1..<max(position + 1, end))
                    position = end
                }
                position += 1
            }
            return position
        case "#{":
            let end = list.close(of: index, limit: range.upperBound)
            readExpression(index + 1..<max(index + 1, end))
            return end + 1
        case "(", "[", "{":
            // An inner `=` gives a second name to a part.
            let end = list.close(of: index, limit: range.upperBound)
            for part in list.arguments(index + 1..<max(index + 1, end)) { readPattern(part, from: start) }
            return end + 1
        default:
            return index + 1
        }
    }

    // MARK: - Templates

    /// Whether `@name` at an index is a value given to a template, and not an attribute of the module.
    private func isInTemplate(_ index: Int) -> Bool {
        language == .elixirTemplate || list.templates.contains { $0.contains(index) }
    }

    /// `:for={order <- @orders}` and `:let={form}` bind names for the rest of the template.
    private mutating func readTagAttribute(_ index: Int, in range: Range<Int>) -> Int {
        let isEvent = list.text(index).hasPrefix("phx-")
        if isEvent, let name = literal(in: index + 1..<min(index + 2, range.upperBound)) { recordEvent(index, name) }
        guard list.isAt(index + 1, "{") else { return index + 1 }
        let end = list.close(of: index + 1, limit: range.upperBound)
        let value = index + 2..<max(index + 2, end)
        boundNames = []
        if list.text(index) == ":let" { readPattern(value) } else { readExpression(value) }
        if isEvent, let name = literal(in: value) { recordEvent(index, name) }
        return end + 1
    }

    private mutating func recordEvent(_ index: Int, _ literal: (value: String, range: SourceRange)) {
        facts.callSites.append(CallSite(
            callee: "attribute:\(list.text(index))", calleeRange: list[index].range, scope: enclosingSymbol ?? "",
            arguments: [CallArgument(index: 0, label: nil, kind: .string, value: literal.value, range: literal.range)]
        ))
    }
}
