import Foundation

// Statements and expressions. Each reader returns the text `RustExpression` reads, when the value has one.
extension RustIndexer {
    /// Longer receivers are shortened, and given up on when that does not help.
    private static let maxExpressionLength = 400
    /// Constructors that hold the value they are given and pass calls on to it.
    private static let transparentConstructors: Set<String> = [
        "Arc::new", "Arc::clone", "Box::new", "Box::pin", "Cell::new", "Cow::Borrowed", "Cow::Owned", "Mutex::new",
        "Ok", "Pin::new", "Rc::new", "Rc::clone", "RefCell::new", "RwLock::new", "Some",
    ]
    /// Methods of `Option`, `Result` and iterators whose closure gets the value inside, and those that get the error.
    private static let elementMethods: Set<String> = [
        "all", "and_then", "any", "filter", "filter_map", "find", "find_map", "flat_map", "for_each", "inspect",
        "is_some_and", "map", "map_or", "map_while", "max_by_key", "min_by_key", "partition", "position", "retain",
        "skip_while", "sort_by", "sort_by_key", "sort_unstable_by", "sort_unstable_by_key", "take_while", "try_for_each",
    ]
    private static let errorMethods: Set<String> = ["map_err", "or_else", "unwrap_or_else"]

    // MARK: - Statements

    /// Reads the statements between two braces. Names they bind are visible up to the end of `range`.
    mutating func readBlock(_ range: Range<Int>) {
        guard !stack.isLow else { return }
        let outerEnd = scope.blockEnd
        scope.blockEnd = range.upperBound
        defer { scope.blockEnd = outerEnd }
        var index = range.lowerBound
        while index < range.upperBound {
            let (prefix, start) = readPrefix(at: index, limit: range.upperBound)
            guard start < range.upperBound else { return }
            if let end = readItem(prefix, at: start, limit: range.upperBound) {
                index = max(end, start + 1)
            } else if list.isAt(start, "let") {
                index = readLet(at: start, limit: range.upperBound)
            } else if let end = readBlockExpression(at: start, limit: range.upperBound) {
                index = end
            } else {
                index = readExpression(from: start, limit: range.upperBound, endingAt: [";"]).end + 1
            }
        }
    }

    /// `let pattern: Type = value else { ... };`
    private mutating func readLet(at keyword: Int, limit: Int) -> Int {
        let end = list.firstIndex(in: keyword..<limit) { list.isAt($0, ";") } ?? limit
        let equals = list.firstIndex(in: keyword..<end) { list.isAt($0, "=") } ?? end
        let colon = list.firstIndex(in: keyword..<equals) { list.isAt($0, ":") } ?? equals
        // `else` after a brace belongs to an `if` inside the value.
        let divergence = equals < end
            ? list.firstIndex(in: equals..<end) { list.isAt($0, "else") && !list.isAt($0 - 1, "}") } : nil
        let type = colon < equals ? readType(colon + 1..<equals) : nil
        let valueEnd = divergence ?? end
        let value = equals < valueEnd ? readExpression(equals + 1..<valueEnd) : nil
        if let divergence { readExpression(divergence + 1..<end) }
        readPattern(
            keyword + 1..<colon, as: .variable, visible: list.offset(end)..<list.offset(scope.blockEnd), type: type,
            value: value
        )
        return end + 1
    }

    /// An expression that ends with its own brace and needs no `;`. Returns `nil` for any other expression.
    private mutating func readBlockExpression(at start: Int, limit: Int) -> Int? {
        guard !stack.isLow else { return nil }
        var index = start
        if list.kind(index) == .lifetime, list.isAt(index + 1, ":") { index += 2 }
        switch list.text(index) {
        case "if", "while": return readConditional(at: index, limit: limit)
        case "for": return readFor(at: index, limit: limit)
        case "match": return readMatch(at: index, limit: limit)
        case "loop", "unsafe", "async", "const", "else", "{", "move":
            var open = index
            while open < limit, ["loop", "unsafe", "async", "const", "else", "move"].contains(list.text(open)) { open += 1 }
            guard list.isAt(open, "{") else { return nil }
            let close = list.close(of: open, limit: limit)
            readBlock(open + 1..<max(close, open + 1))
            return close + 1
        default: return nil
        }
    }

    /// The brace that opens the body after a condition. A `match` or `unsafe` in the condition has braces of its own.
    private func bodyOpening(from start: Int, limit: Int) -> Int {
        var index = start
        while let open = list.firstIndex(in: index..<limit, where: { list.isAt($0, "{") }) {
            let hasOwnBlock = ["unsafe", "loop", "else"].contains(list.text(open - 1))
                || list.firstIndex(in: index..<open) { list.isAt($0, "match") } != nil
            guard hasOwnBlock else { return open }
            index = list.close(of: open, limit: limit) + 1
            guard index < limit else { return limit }
        }
        return limit
    }

    /// `if` and `while`, with `let` patterns joined by `&&`, and any `else`.
    private mutating func readConditional(at keyword: Int, limit: Int) -> Int {
        let open = bodyOpening(from: keyword + 1, limit: limit)
        let close = list.close(of: open, limit: limit)
        var start = keyword + 1
        while start < open {
            let end = list.firstIndex(in: start..<open) { list.isAt($0, "&&") && $0 > start } ?? open
            if list.isAt(start, "let") {
                let equals = list.firstIndex(in: start..<end) { list.isAt($0, "=") } ?? end
                let value = equals < end ? readExpression(equals + 1..<end, allowsLiteral: false) : nil
                readPattern(
                    start + 1..<equals, as: .variable, visible: list.offset(end)..<list.offset(close), value: value
                )
            } else {
                readExpression(start..<end, allowsLiteral: false)
            }
            start = end + 1
        }
        if open < limit { readBlock(open + 1..<max(close, open + 1)) }
        guard list.isAt(close + 1, "else"), close + 1 < limit else { return close + 1 }
        return readBlockExpression(at: list.isAt(close + 2, "if") ? close + 2 : close + 1, limit: limit) ?? close + 2
    }

    private mutating func readFor(at keyword: Int, limit: Int) -> Int {
        let open = bodyOpening(from: keyword + 1, limit: limit)
        let close = list.close(of: open, limit: limit)
        let separator = list.firstIndex(in: keyword + 1..<max(open, keyword + 1)) { list.isAt($0, "in") } ?? open
        let value = separator < open ? readExpression(separator + 1..<open, allowsLiteral: false) : nil
        readPattern(
            keyword + 1..<separator, as: .variable, visible: list.offset(open)..<list.offset(close), value: value.map { $0 + "*" }
        )
        if open < limit { readBlock(open + 1..<max(close, open + 1)) }
        return close + 1
    }

    private mutating func readMatch(at keyword: Int, limit: Int) -> Int {
        let open = bodyOpening(from: keyword + 1, limit: limit)
        let end = list.close(of: open, limit: limit)
        let value = keyword + 1 < open ? readExpression(keyword + 1..<open, allowsLiteral: false) : nil
        var index = open + 1
        while index < end {
            let (_, start) = readPrefix(at: index, limit: end)
            guard let arrow = list.firstIndex(in: start..<max(end, start), where: { list.isAt($0, "=>") }) else { break }
            let guardStart = list.firstIndex(in: start..<arrow) { list.isAt($0, "if") } ?? arrow
            let bodyEnd: Int
            if guardStart < arrow { readExpression(guardStart + 1..<arrow, allowsLiteral: false) }
            if list.isAt(arrow + 1, "{") {
                bodyEnd = list.close(of: arrow + 1, limit: end)
                readBlock(arrow + 2..<max(bodyEnd, arrow + 2))
                index = list.isAt(bodyEnd + 1, ",") ? bodyEnd + 2 : bodyEnd + 1
            } else {
                bodyEnd = readExpression(from: arrow + 1, limit: end, endingAt: [","]).end
                index = bodyEnd + 1
            }
            readPattern(
                start..<guardStart, as: .variable, visible: list.offset(guardStart)..<list.offset(bodyEnd), value: value
            )
        }
        return end + 1
    }

    // MARK: - Expressions

    @discardableResult
    mutating func readExpression(_ range: Range<Int>, allowsLiteral: Bool = true) -> String? {
        readExpression(from: range.lowerBound, limit: range.upperBound, allowsLiteral: allowsLiteral).value
    }

    /// Reads up to `limit` or one of `terminators`. The value is that of the expression when it is one operand.
    ///
    /// - Parameter allowsLiteral: Whether `Name { ... }` is a struct. In a condition the brace starts the body.
    mutating func readExpression(
        from start: Int, limit: Int, endingAt terminators: Set<String> = [], allowsLiteral: Bool = true
    ) -> (end: Int, value: String?) {
        guard !stack.isLow else { return (limit, nil) }
        var index = start
        var value: String?
        var operands = 0
        while index < limit, !(list.kind(index) == .punctuation && terminators.contains(list.text(index))) {
            if operands == 0, ["&", "&&", "*", "mut"].contains(list.text(index)) {
                index += 1
                continue
            }
            if list.isAt(index, "as"), operands == 1 {
                let path = isPathStart(index + 1) ? readPath(at: index + 1, limit: limit, as: .typeReference) : nil
                value = path.map { "<\($0.text)>" }
                index = path?.end ?? index + 1
                continue
            }
            let operand = readOperand(at: index, limit: limit, endingAt: terminators, allowsLiteral: allowsLiteral)
            operands += 1
            value = operands == 1 ? operand.value : nil
            index = max(operand.end, index + 1)
        }
        return (min(index, limit), value)
    }

    /// Reads one value with the members and calls that follow it, or one operator.
    mutating func readOperand(
        at start: Int, limit: Int, endingAt terminators: Set<String> = [], allowsLiteral: Bool = true
    ) -> (end: Int, value: String?) {
        if let end = readBlockExpression(at: start, limit: limit) {
            return readMembers(of: nil, at: end, limit: limit, chainedOn: nil)
        }
        let token = list[start]
        switch token.text {
        case _ where token.kind == .string:
            let type = token.isRustString ? (token.text.hasPrefix("b") ? "<[u8]>" : "<str>") : "<char>"
            return readMembers(of: type, at: start + 1, limit: limit, chainedOn: nil)
        case _ where token.kind == .number:
            return readMembers(of: nil, at: start + 1, limit: limit, chainedOn: nil)
        case "(":
            let close = list.close(of: start, limit: limit)
            let arguments = readArguments(start + 1..<max(close, start + 1))
            let value = arguments.count == 1 && !list.isAt(close - 1, ",") ? arguments[0].value : nil
            return readMembers(of: value, at: close + 1, limit: limit, chainedOn: nil)
        case "[":
            let close = list.close(of: start, limit: limit)
            readArguments(start + 1..<max(close, start + 1))
            return readMembers(of: nil, at: close + 1, limit: limit, chainedOn: nil)
        case "#" where list.isAt(start + 1, "["):
            return (list.close(of: start + 1, limit: limit) + 1, nil)
        case "|", "||", "move", "async":
            return (readClosure(at: start, limit: limit, endingAt: terminators), nil)
        case "." where list.isIdentifier(start + 1):
            return readMembers(of: nil, at: start, limit: limit, chainedOn: nil)
        case _ where isPathStart(start):
            return readPathValue(at: start, limit: limit, allowsLiteral: allowsLiteral)
        default:
            return (start + 1, nil)
        }
    }

    private mutating func readClosure(at start: Int, limit: Int, endingAt terminators: Set<String>) -> Int {
        let values = closureValues
        closureValues = [:]
        var index = start
        while list.isAt(index, "move") || list.isAt(index, "async") { index += 1 }
        guard list.isAt(index, "|") || list.isAt(index, "||") else { return max(index, start + 1) }
        let firstBinding = facts.bindings.count
        if list.isAt(index, "|") {
            let close = list.firstIndex(in: index + 1..<limit) { list.isAt($0, "|") } ?? limit
            for (position, part) in splitTypes(index + 1..<close).enumerated() {
                let colon = list.firstIndex(in: part) { list.isAt($0, ":") } ?? part.upperBound
                let type = colon < part.upperBound ? readType(colon + 1..<part.upperBound) : nil
                readPattern(
                    part.lowerBound..<colon, as: .parameter, visible: list.offset(close)..<list.offset(limit), type: type,
                    value: values[position]
                )
            }
            index = close
        }
        index += 1
        let parameters = firstBinding..<facts.bindings.count
        if list.isAt(index, "->") {
            let body = list.firstIndex(in: index..<limit) { list.isAt($0, "{") } ?? limit
            readType(index + 1..<max(body, index + 1))
            index = body
        }
        // A closure ends where the argument or statement it is in does.
        let end = readExpression(from: min(index, limit), limit: limit, endingAt: terminators.union([",", ";"])).end
        for binding in parameters { facts.bindings[binding].visibleTo = list.offset(end) }
        return end
    }

    /// A path, and the call, macro or struct literal it starts.
    private mutating func readPathValue(at start: Int, limit: Int, allowsLiteral: Bool) -> (end: Int, value: String?) {
        let path = readPath(at: start, limit: limit, as: .identifier)
        let next = path.end
        if list.isAt(next, "!"), next + 1 < limit, list.isOpenBracket(next + 1) {
            let close = list.close(of: next + 1, limit: limit)
            readMacroArguments(next + 2..<max(close, next + 2))
            let value = path.text == "format" ? "<String>" : nil
            return readMembers(of: value, at: close + 1, limit: limit, chainedOn: nil)
        }
        if list.isAt(next, "("), next < limit {
            let close = list.close(of: next, limit: limit)
            let arguments = readArguments(next + 1..<max(close, next + 1))
            recordCall(path.text, callee: path.last, arguments: arguments, chainedOn: nil)
            let name = path.text.components(separatedBy: "::").suffix(2).joined(separator: "::")
            let holdsArgument = Self.transparentConstructors.contains(name) && arguments.count == 1
            let value = holdsArgument ? arguments[0].value : "\(path.text)()"
            return readMembers(of: value, at: close + 1, limit: limit, chainedOn: list[path.last].range.offset)
        }
        if allowsLiteral, list.isAt(next, "{"), next < limit, isLiteral(path, open: next) {
            let close = list.close(of: next, limit: limit)
            readLiteralFields(next + 1..<max(close, next + 1), of: path.text)
            return readMembers(of: "\(path.text){}", at: close + 1, limit: limit, chainedOn: nil)
        }
        return readMembers(of: path.text, at: next, limit: limit, chainedOn: nil)
    }

    /// A struct's name starts with a capital, which tells `Order { id }` from a block after a variable.
    private func isLiteral(_ path: Path, open: Int) -> Bool {
        let name = list.text(path.last)
        return name == "Self" || name.first?.isUppercase == true
    }

    private mutating func readLiteralFields(_ range: Range<Int>, of path: String) {
        var index = range.lowerBound
        while index < range.upperBound {
            if list.isIdentifier(index), list.isAt(index + 1, ":") {
                refer(to: index, as: .memberAccess, qualifier: "\(path){}.")
                index += 2
            }
            index = readExpression(from: index, limit: range.upperBound, endingAt: [","]).end + 1
        }
    }

    // MARK: - Members

    /// Reads `.name`, `.name(...)`, `?`, `[...]` and `.await` after a value.
    private mutating func readMembers(
        of value: String?, at start: Int, limit: Int, chainedOn call: Int?
    ) -> (end: Int, value: String?) {
        var value = value
        var call = call
        var index = start
        while index < limit {
            if list.isAt(index, "?") {
                value = value.map { $0 + "?" }
                index += 1
            } else if list.isAt(index, "[") {
                let close = list.close(of: index, limit: limit)
                readExpression(index + 1..<max(close, index + 1))
                value = value.map { $0 + "[]" }
                index = close + 1
            } else if list.isAt(index, "("), index > start {
                // The result of a call that is called itself.
                let close = list.close(of: index, limit: limit)
                readArguments(index + 1..<max(close, index + 1))
                value = nil
                index = close + 1
            } else if list.isAt(index, "."), list.isAt(index + 1, "await") {
                value = value.map { $0 + "^" }
                index += 2
            } else if list.isAt(index, "."), list.kind(index + 1) == .number {
                value = value.map { "\($0).\(list.text(index + 1))" }
                index += 2
            } else if list.isAt(index, "."), list.isIdentifier(index + 1), index + 1 < limit {
                (index, value) = readMember(at: index + 1, of: value, limit: limit, chainedOn: &call)
            } else {
                break
            }
        }
        return (index, value.flatMap(Self.shortened))
    }

    private mutating func readMember(
        at name: Int, of receiver: String?, limit: Int, chainedOn call: inout Int?
    ) -> (Int, String?) {
        let receiver = receiver.flatMap(Self.shortened)
        let qualifier = receiver.map { $0 + "." } ?? Self.unknownReceiver
        var next = name + 1
        if list.isAt(next, "::"), list.isAt(next + 1, "<"), let close = closeAngle(of: next + 1, limit: limit) {
            for part in splitTypes(next + 2..<close) { readType(part) }
            next = close + 1
        }
        let text = list.text(name)
        guard list.isAt(next, "("), next < limit else {
            refer(to: name, as: .memberAccess, qualifier: qualifier)
            return (next, receiver.map { "\($0).\(text)" })
        }
        refer(to: name, as: .call, qualifier: qualifier)
        let close = list.close(of: next, limit: limit)
        var values: [Int: String] = [:]
        if let receiver, Self.elementMethods.contains(text) {
            // `sort_by` compares two elements.
            values = [0: receiver + "*", 1: receiver + "*"]
        } else if let receiver, Self.errorMethods.contains(text) {
            values = [0: receiver + "!"]
        }
        let arguments = readArguments(next + 1..<max(close, next + 1), closuresReceive: values)
        recordCall(text, callee: name, arguments: arguments, chainedOn: call)
        call = list[name].range.offset
        return (close + 1, receiver.map { "\($0).\(text)()" })
    }

    /// A builder can chain hundreds of calls. Repeated ones give the same builder again, so one of them is enough.
    static func shortened(_ value: String) -> String? {
        guard value.utf8.count > maxExpressionLength else { return value }
        var parts: [Substring] = []
        for part in value.split(separator: ".", omittingEmptySubsequences: false) where part != parts.last || !part.hasSuffix("()") {
            parts.append(part)
        }
        let result = parts.joined(separator: ".")
        return result.utf8.count > maxExpressionLength ? nil : result
    }

    // MARK: - Arguments

    struct Argument {
        let range: Range<Int>
        let value: String?
    }

    /// Reads a list of expressions. A closure's parameters can hold commas, so each one is read to find its end.
    ///
    /// - Parameter values: What each parameter of a closure among the arguments stands for, by its position.
    @discardableResult
    mutating func readArguments(_ range: Range<Int>, closuresReceive values: [Int: String] = [:]) -> [Argument] {
        var arguments: [Argument] = []
        var index = range.lowerBound
        defer { closureValues = [:] }
        while index < range.upperBound {
            closureValues = values
            let (end, value) = readExpression(from: index, limit: range.upperBound, endingAt: [","])
            if end > index { arguments.append(Argument(range: index..<end, value: value)) }
            index = end + 1
        }
        return arguments
    }

    /// A macro can take anything. What looks like expressions is read as such, so names in `println!` and
    /// `assert_eq!` can be followed.
    private mutating func readMacroArguments(_ range: Range<Int>) {
        var index = range.lowerBound
        while index < range.upperBound {
            index = readExpression(from: index, limit: range.upperBound, endingAt: [",", ";", "=>"]).end + 1
        }
    }

    // MARK: - Call sites

    /// Keeps a call that passes a string, and calls chained on one, for the framework rules.
    private mutating func recordCall(_ name: String, callee: Int, arguments: [Argument], chainedOn call: Int?) {
        let previous = call.flatMap { recordedCalls.contains($0) ? $0 : nil }
        let hasString = arguments.contains { $0.range.count == 1 && list[$0.range.lowerBound].isRustString }
        guard hasString || previous != nil else { return }
        let range = list[callee].range
        recordedCalls.insert(range.offset)
        facts.callSites.append(CallSite(
            callee: name, calleeRange: range, scope: scope.name,
            arguments: arguments.enumerated().flatMap { callArguments($1.range, at: $0) }, argumentCount: arguments.count,
            chainedOn: previous
        ))
    }

    private func callArguments(_ range: Range<Int>, at position: Int) -> [CallArgument] {
        if range.count == 1, list[range.lowerBound].isRustString {
            let token = list[range.lowerBound]
            return [CallArgument(index: position, label: nil, kind: .string, value: token.rustStringContents, range: token.range)]
        }
        return names(in: range, at: position, wrappers: [])
    }

    /// The names an argument passes on: itself when it is a plain path, or those given to the calls it chains, as
    /// in `get(list).post(create)` and `web::get().to(list)`.
    private func names(in range: Range<Int>, at position: Int, wrappers: [String]) -> [CallArgument] {
        guard !stack.isLow else { return [] }
        let start = list.isAt(range.lowerBound, "&") ? range.lowerBound + 1 : range.lowerBound
        var segments: [Int] = []
        var wrappers = wrappers
        var found: [CallArgument] = []
        var index = start
        while index < range.upperBound {
            if isPathStart(index), !list.isAt(index, "::"), !list.isAt(index, "<") {
                segments.append(index)
                index += 1
            } else if list.isAt(index, "::") || list.isAt(index, ".") {
                if list.isAt(index, ".") { segments = [] }
                index += 1
                if list.isAt(index, "<"), let close = closeAngle(of: index, limit: range.upperBound) { index = close + 1 }
            } else if list.isAt(index, "("), let name = segments.last {
                let close = list.close(of: index, limit: range.upperBound)
                // `nest("/api", orders::routes())` passes what a function makes, which is known by the function.
                if close == index + 1, close + 1 == range.upperBound, wrappers.isEmpty { break }
                wrappers.append(list.text(name))
                if let argument = list.splitAtCommas(index + 1..<max(close, index + 1)).first {
                    found += names(in: argument, at: position, wrappers: wrappers).filter { $0.wrappers == wrappers }
                }
                segments = []
                index = close + 1
            } else {
                return found
            }
        }
        guard let last = segments.last else { return found }
        return found + [CallArgument(
            index: position, label: nil, kind: .name, value: segments.map(list.text).joined(separator: "::"),
            range: list[last].range, segments: segments.map { list[$0].range }, wrappers: wrappers
        )]
    }
}
