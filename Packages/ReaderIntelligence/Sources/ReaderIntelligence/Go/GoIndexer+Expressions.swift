import Foundation

// Expressions. Each reader returns the text `GoExpression` reads, when the value has one.
extension GoIndexer {
    private static let maxExpressionLength = 400

    /// Reads a list of expressions and returns the value of each.
    @discardableResult
    mutating func readExpressions(_ range: Range<Int>, allowsLiteral: Bool = true) -> [String?] {
        list.splitAtCommas(range).map { readExpression($0, allowsLiteral: allowsLiteral) }
    }

    /// The value is that of the expression when it is one operand.
    ///
    /// - Parameter allowsLiteral: Whether `Name{...}` is a value. In a header the brace starts the body.
    @discardableResult
    mutating func readExpression(_ range: Range<Int>, allowsLiteral: Bool = true) -> String? {
        guard !stack.isLow else { return nil }
        var index = range.lowerBound
        var value: String?
        var operands = 0
        var receives = false
        while index < range.upperBound {
            if operands == 0, ["&", "*", "<-", "range"].contains(list.text(index)) {
                receives = receives || list.isAt(index, "<-")
                index += 1
                continue
            }
            let operand = readOperand(at: index, limit: range.upperBound, allowsLiteral: allowsLiteral)
            operands += 1
            value = operands == 1 ? operand.value : nil
            index = max(operand.end, index + 1)
        }
        return receives ? value.map { $0 + "<-" } : value
    }

    private mutating func readOperand(at start: Int, limit: Int, allowsLiteral: Bool) -> (end: Int, value: String?) {
        let token = list[start]
        switch token.text {
        case _ where token.kind == .string:
            return readMembers(of: token.isGoString ? "<string>" : nil, at: start + 1, limit: limit, allowsLiteral: allowsLiteral)
        case _ where token.kind == .identifier:
            return readName(at: start, limit: limit, allowsLiteral: allowsLiteral)
        case "func":
            return readFunctionLiteral(at: start, limit: limit)
        case "(":
            let close = list.close(of: start, limit: limit)
            let value = readExpression(start + 1..<max(close, start + 1))
            return readMembers(of: value, at: close + 1, limit: limit, allowsLiteral: allowsLiteral)
        case "[", "map", "chan", "struct", "interface":
            let type = parseType(at: start, limit: limit)
            return readMembers(of: "<\(type.text)>", at: type.end, limit: limit, allowsLiteral: true, isType: true)
        case "{":
            // The value of an element whose type the list around it states.
            let close = list.close(of: start, limit: limit)
            readElements(start + 1..<max(close, start + 1), of: nil)
            return (close + 1, nil)
        default:
            return (start + 1, nil)
        }
    }

    private mutating func readFunctionLiteral(at keyword: Int, limit: Int) -> (end: Int, value: String?) {
        let open = keyword + 1
        guard list.isAt(open, "(") else { return (open, nil) }
        let body = endOfSignature(at: open, limit: limit)
        guard list.isAt(body, "{") else {
            let type = parseType(at: keyword, limit: limit)
            return readMembers(of: "<\(type.text)>", at: type.end, limit: limit, allowsLiteral: true, isType: true)
        }
        let close = list.close(of: body, limit: limit)
        var signature = ""
        readingBlock(to: close) { indexer in
            let visible = indexer.list.offset(body)..<max(indexer.list.offset(body), indexer.list.offset(close))
            signature = indexer.parseSignature(at: open, limit: body, visible: visible).text
            indexer.readStatements(body + 1..<max(close, body + 1))
        }
        return readMembers(of: "<\(signature)>", at: close + 1, limit: limit, allowsLiteral: false)
    }

    private mutating func readName(at start: Int, limit: Int, allowsLiteral: Bool) -> (end: Int, value: String?) {
        let name = list.text(start)
        // `new` and `make` take a type, and give a value of it.
        if name == "new" || name == "make", list.isAt(start + 1, "("), start + 1 < limit {
            refer(to: start, as: .call)
            let close = list.close(of: start + 1, limit: limit)
            let parts = list.splitAtCommas(start + 2..<max(close, start + 2))
            let type = parts.first.map { parseType(at: $0.lowerBound, limit: $0.upperBound).text }
            for part in parts.dropFirst() { readExpression(part) }
            return readMembers(of: type.map { "<\($0)>" }, at: close + 1, limit: limit, allowsLiteral: allowsLiteral)
        }
        refer(to: start, as: isCalled(start + 1, limit: limit) ? .call : .identifier)
        if name == "append", list.isAt(start + 1, "("), start + 1 < limit {
            let close = list.close(of: start + 1, limit: limit)
            let values = readExpressions(start + 2..<max(close, start + 2))
            return readMembers(of: values.first ?? nil, at: close + 1, limit: limit, allowsLiteral: allowsLiteral)
        }
        return readMembers(of: name, at: start + 1, limit: limit, allowsLiteral: allowsLiteral, callee: start)
    }

    /// Whether what follows a name calls it: `name(` or `name[T](`.
    private func isCalled(_ next: Int, limit: Int) -> Bool {
        if next < limit, list.isAt(next, "[") { return list.isAt(list.close(of: next, limit: limit) + 1, "(") }
        return next < limit && list.isAt(next, "(")
    }

    // MARK: - Members

    /// Reads `.name`, `(...)`, `[...]`, `.(Type)` and a literal's `{...}` after a value.
    ///
    /// - Parameters:
    ///   - callee: The index of the last name read, which a call after it runs.
    ///   - isType: Whether the value so far is a type, so `(...)` converts to it and `{...}` makes one.
    private mutating func readMembers(
        of value: String?, at start: Int, limit: Int, allowsLiteral: Bool, callee: Int? = nil, isType: Bool = false
    ) -> (end: Int, value: String?) {
        var value = value
        var callee = callee
        var call: Int?
        var index = start
        while index < limit {
            if list.isAt(index, "."), list.isIdentifier(index + 1), index + 1 < limit {
                let name = index + 1
                let receiver = value.flatMap(Self.shortened)
                refer(to: name, as: isCalled(name + 1, limit: limit) ? .call : .memberAccess, qualifier: receiver ?? Self.unknownReceiver)
                value = receiver.map { "\($0).\(list.text(name))" }
                callee = name
                index = name + 1
            } else if list.isAt(index, "."), list.isAt(index + 1, "(") {
                let close = list.close(of: index + 1, limit: limit)
                let isSwitch = list.isAt(index + 2, "type")
                value = isSwitch ? value : "<\(parseType(at: index + 2, limit: close).text)>"
                index = close + 1
            } else if list.isAt(index, "(") {
                let close = list.close(of: index, limit: limit)
                let arguments = list.splitAtCommas(index + 1..<max(close, index + 1))
                for argument in arguments { readExpression(argument) }
                if let callee {
                    recordCall(callee: callee, from: start, arguments: arguments, chainedOn: call)
                    call = list[callee].range.offset
                }
                if !(isType && index == start) { value = value.map { $0 + "()" } }
                callee = nil
                index = close + 1
            } else if list.isAt(index, "[") {
                let close = list.close(of: index, limit: limit)
                let inner = index + 1..<max(close, index + 1)
                // `items[1:]` is a slice of the same type.
                let isSlice = list.firstIndex(in: inner) { list.isAt($0, ":") } != nil
                let isInstance = list.isAt(close + 1, "{") || list.isAt(close + 1, "(")
                if isInstance { readTypeArguments(inner) } else { readUntilColons(inner) }
                if !isSlice { value = value.map { $0 + "[]" } }
                index = close + 1
            } else if list.isAt(index, "{"), allowsLiteral, isType && index == start || callee != nil || list.isAt(index - 1, "]") {
                let close = list.close(of: index, limit: limit)
                let type = value.map { literalType($0) }
                readElements(index + 1..<max(close, index + 1), of: type)
                value = type
                callee = nil
                index = close + 1
            } else {
                break
            }
        }
        return (index, value.flatMap(Self.shortened))
    }

    /// The value of a literal: `<orders.Order>` for `orders.Order{}` and `<Page>` for `Page[Order]{}`.
    private func literalType(_ value: String) -> String {
        value.hasPrefix("<") ? value : "<\(value.replacingOccurrences(of: "[]", with: ""))>"
    }

    /// `[int, Order]` before a call or literal holds types, and an index reads the same names.
    private mutating func readTypeArguments(_ range: Range<Int>) {
        for part in list.splitAtCommas(range) {
            if startsType(part.lowerBound) {
                let type = parseType(at: part.lowerBound, limit: part.upperBound)
                if type.end < part.upperBound { readExpression(type.end..<part.upperBound) }
            } else {
                readExpression(part)
            }
        }
    }

    private mutating func readUntilColons(_ range: Range<Int>) {
        var start = range.lowerBound
        while start < range.upperBound {
            let end = list.firstIndex(in: start..<range.upperBound) { list.isAt($0, ":") } ?? range.upperBound
            if start < end { readExpressions(start..<end) }
            start = end + 1
        }
    }

    /// The elements of a literal. `Name: value` names a field of a struct, or a key of a map.
    private mutating func readElements(_ range: Range<Int>, of type: String?) {
        guard !stack.isLow else { return }
        for part in list.splitAtCommas(range) {
            // The `;` that the lexer adds before a closing brace on its own line ends no statement here.
            let end = list.isAt(part.upperBound - 1, ";") ? part.upperBound - 1 : part.upperBound
            guard part.lowerBound < end else { continue }
            let colon = list.firstIndex(in: part.lowerBound..<end) { list.isAt($0, ":") }
            var start = part.lowerBound
            if let colon {
                if colon == start + 1, list.isIdentifier(start), let type {
                    refer(to: start, as: .memberAccess, qualifier: type)
                } else {
                    readElement(start..<colon, of: nil)
                }
                start = colon + 1
            }
            readElement(start..<max(start, end), of: type)
        }
    }

    /// An element of a slice or map can leave out its type, as in `[]Order{{ID: 1}}`.
    private mutating func readElement(_ range: Range<Int>, of type: String?) {
        guard list.isAt(range.lowerBound, "{"), range.lowerBound < range.upperBound else {
            readExpression(range)
            return
        }
        let close = list.close(of: range.lowerBound, limit: range.upperBound)
        readElements(range.lowerBound + 1..<max(close, range.lowerBound + 1), of: type.map { $0 + "[]" })
    }

    /// Repeated calls of a builder give the same builder, so one of them is enough in a long chain.
    static func shortened(_ value: String) -> String? {
        guard value.utf8.count > maxExpressionLength else { return value }
        var parts: [Substring] = []
        for part in value.split(separator: ".", omittingEmptySubsequences: false) where part != parts.last || !part.hasSuffix("()") {
            parts.append(part)
        }
        let result = parts.joined(separator: ".")
        return result.utf8.count > maxExpressionLength ? nil : result
    }

    // MARK: - Call sites

    /// Keeps a call that passes a string, and calls chained on one, for the framework rules.
    private mutating func recordCall(callee: Int, from start: Int, arguments: [Range<Int>], chainedOn call: Int?) {
        let previous = call.flatMap { recordedCalls.contains($0) ? $0 : nil }
        let hasString = arguments.contains { $0.count == 1 && list[$0.lowerBound].isGoString }
        guard hasString || previous != nil else { return }
        let range = list[callee].range
        recordedCalls.insert(range.offset)
        facts.callSites.append(CallSite(
            callee: list.text(callee), calleeRange: range, scope: scope,
            arguments: arguments.enumerated().flatMap { callArguments($1, at: $0) }, argumentCount: arguments.count,
            chainedOn: previous
        ))
    }

    private func callArguments(_ range: Range<Int>, at position: Int) -> [CallArgument] {
        let token = list[range.lowerBound]
        if range.count == 1, token.isGoString {
            return [CallArgument(index: position, label: nil, kind: .string, value: token.goStringContents, range: token.range)]
        }
        return names(in: range, at: position, wrappers: [])
    }

    /// The name an argument passes: a function, a method value, the type of a literal, or the function whose result
    /// it is, with the names that function is given.
    private func names(in range: Range<Int>, at position: Int, wrappers: [String]) -> [CallArgument] {
        guard !stack.isLow else { return [] }
        var segments: [Int] = []
        var index = list.isAt(range.lowerBound, "&") ? range.lowerBound + 1 : range.lowerBound
        while index < range.upperBound, list.isIdentifier(index) {
            segments.append(index)
            guard list.isAt(index + 1, "."), list.isIdentifier(index + 2), index + 2 < range.upperBound else { break }
            index += 2
        }
        guard let last = segments.last else { return [] }
        let argument = CallArgument(
            index: position, label: nil, kind: .name, value: segments.map(list.text).joined(separator: "."),
            range: list[last].range, segments: segments.map { list[$0].range }, wrappers: wrappers
        )
        let next = last + 1
        if next >= range.upperBound { return [argument] }
        guard list.isOpenBracket(next), list.close(of: next, limit: range.upperBound) == range.upperBound - 1 else { return [] }
        guard list.isAt(next, "("), let inner = list.splitAtCommas(next + 1..<range.upperBound - 1).first else { return [argument] }
        return [argument] + names(in: inner, at: position, wrappers: wrappers + [list.text(last)])
    }
}
