import Foundation

// Written types, signatures and type parameters.
extension GoIndexer {
    struct ParsedType {
        let text: String
        /// The index after the type.
        let end: Int
        /// The index after the type's name, before any type arguments.
        var nameEnd: Int
    }

    /// Reads a type, records the names in it, and returns it as `GoTypeText` reads it.
    ///
    /// - Parameter name: The qualified name under which the fields of an unnamed struct are declared.
    mutating func parseType(at start: Int, limit: Int, named name: String? = nil) -> ParsedType {
        guard start < limit, !stack.isLow else { return ParsedType(text: "", end: limit, nameEnd: limit) }
        func prefixed(_ prefix: String, _ type: ParsedType) -> ParsedType {
            ParsedType(text: prefix + type.text, end: type.end, nameEnd: type.nameEnd)
        }
        switch list.text(start) {
        case "*":
            return prefixed("*", parseType(at: start + 1, limit: limit, named: name))
        case "...":
            return prefixed("[]", parseType(at: start + 1, limit: limit, named: name))
        case "~":
            return parseType(at: start + 1, limit: limit)
        case "(":
            let close = list.close(of: start, limit: limit)
            let inner = parseType(at: start + 1, limit: close)
            return ParsedType(text: inner.text, end: close + 1, nameEnd: inner.nameEnd)
        case "[":
            let close = list.close(of: start, limit: limit)
            if start + 1 < close, !list.isAt(start + 1, "...") { _ = readExpressions(start + 1..<close) }
            return prefixed("[]", parseType(at: close + 1, limit: limit, named: name))
        case "map" where list.isAt(start + 1, "["):
            let close = list.close(of: start + 1, limit: limit)
            let key = parseType(at: start + 2, limit: close)
            return prefixed("map[\(key.text)]", parseType(at: close + 1, limit: limit, named: name))
        case "<-":
            return parseType(at: start + 1, limit: limit)
        case "chan":
            return prefixed("chan ", parseType(at: list.isAt(start + 1, "<-") ? start + 2 : start + 1, limit: limit))
        case "func":
            let signature = parseSignature(at: start + 1, limit: limit)
            return ParsedType(text: signature.text, end: signature.end, nameEnd: signature.end)
        case "struct" where list.isAt(start + 1, "{"), "interface" where list.isAt(start + 1, "{"):
            let close = list.close(of: start + 1, limit: limit)
            let body = start + 2..<max(close, start + 2)
            guard list.isAt(start, "struct") else {
                readUnnamedInterface(body)
                return ParsedType(text: "_", end: close + 1, nameEnd: close + 1)
            }
            guard let name else {
                let offset = list.offset(start + 1)
                _ = readFields(body, ofStructAt: offset)
                return ParsedType(text: "struct@\(offset)", end: close + 1, nameEnd: close + 1)
            }
            let outer = scope
            scope = name
            _ = readFields(body)
            scope = outer
            return ParsedType(text: "struct:\(name)", end: close + 1, nameEnd: close + 1)
        default:
            return parseNamedType(at: start, limit: limit)
        }
    }

    /// `Order`, `orders.Order` or `Page[Order]`.
    private mutating func parseNamedType(at start: Int, limit: Int) -> ParsedType {
        guard list.isIdentifier(start) else { return ParsedType(text: "_", end: start + 1, nameEnd: start + 1) }
        var text = list.text(start)
        var end = start + 1
        refer(to: start, as: .typeReference)
        if list.isAt(end, "."), list.isIdentifier(end + 1), end + 1 < limit {
            refer(to: end + 1, as: .typeReference, qualifier: text)
            text += ".\(list.text(end + 1))"
            end += 2
        }
        let nameEnd = end
        if list.isAt(end, "["), end < limit, !list.isAt(end + 1, "]") {
            let close = list.close(of: end, limit: limit)
            let arguments = list.splitAtCommas(end + 1..<close).map { parseType(at: $0.lowerBound, limit: $0.upperBound).text }
            text += "[\(arguments.joined(separator: ","))]"
            end = close + 1
        }
        return ParsedType(text: text, end: end, nameEnd: nameEnd)
    }

    /// The names in the methods of an interface without a name.
    private mutating func readUnnamedInterface(_ range: Range<Int>) {
        var index = range.lowerBound
        while index < range.upperBound {
            let end = statementEnd(from: index, limit: range.upperBound)
            if list.isIdentifier(index), list.isAt(index + 1, "(") {
                _ = parseSignature(at: index + 1, limit: end)
            } else if index + 1 < end {
                _ = parseType(at: list.isIdentifier(index) && !list.isAt(index + 1, ".") ? index + 1 : index, limit: end)
            }
            index = end + 1
        }
    }

    /// The rest of `~int | string`.
    mutating func readUnion(_ range: Range<Int>) -> Int {
        var index = range.lowerBound
        while index < range.upperBound {
            index = list.isAt(index, "|") ? index + 1 : parseType(at: index, limit: range.upperBound).end
        }
        return index
    }

    // MARK: - Signatures

    /// Where the parameters and results that start at `open` end, which is where a function's body starts.
    func endOfSignature(at open: Int, limit: Int) -> Int {
        var index = list.close(of: open, limit: limit) + 1
        if list.isAt(index, "(") { return min(list.close(of: index, limit: limit) + 1, limit) }
        // One result is a type, which can have braces of its own.
        while index < limit, !list.isAt(index, "{"), !list.isAt(index, ";"), !list.isAt(index, ","), !list.isAt(index, ")") {
            let hasBraces = (list.isAt(index, "struct") || list.isAt(index, "interface")) && list.isAt(index + 1, "{")
            index = hasBraces ? list.close(of: index + 1, limit: limit) + 1
                : list.isOpenBracket(index) ? list.close(of: index, limit: limit) + 1 : index + 1
        }
        return min(index, limit)
    }

    /// `(a, b int) (Order, error)` as `func(int,int)(Order,error)`.
    ///
    /// - Parameter visible: Where the names of parameters and results can be used. `nil` when they name nothing, as in
    ///   an interface.
    mutating func parseSignature(at open: Int, limit: Int, visible: Range<Int>? = nil) -> ParsedType {
        guard list.isAt(open, "(") else { return ParsedType(text: "func()()", end: open, nameEnd: open) }
        let close = list.close(of: open, limit: limit)
        let parameters = readParameters(open + 1..<max(close, open + 1), visible: visible)
        var results: [String] = []
        var end = close + 1
        if list.isAt(end, "("), end < limit {
            let resultsClose = list.close(of: end, limit: limit)
            results = readParameters(end + 1..<max(resultsClose, end + 1), visible: visible)
            end = resultsClose + 1
        } else if end < limit, startsType(end) {
            let type = parseType(at: end, limit: limit)
            results = [type.text]
            end = type.end
        }
        let text = "func(\(parameters.joined(separator: ",")))(\(results.joined(separator: ",")))"
        return ParsedType(text: text, end: min(end, limit), nameEnd: min(end, limit))
    }

    func startsType(_ index: Int) -> Bool {
        list.isIdentifier(index)
            || ["*", "[", "map", "chan", "func", "struct", "interface", "<-"].contains { list.isAt(index, $0) }
    }

    /// Reads parameters or results and returns the type of each one. They are either all named or all unnamed.
    private mutating func readParameters(_ range: Range<Int>, visible: Range<Int>?) -> [String] {
        let parts = list.splitAtCommas(range)
        let areNamed = parts.contains(where: isNamedParameter)
        guard areNamed else { return parts.map { parseType(at: $0.lowerBound, limit: $0.upperBound).text } }
        // `a, b int` gives both the type after the last of them.
        var types: [String] = []
        for part in parts.reversed() {
            let hasType = part.count > 1
            let type = hasType ? parseType(at: part.lowerBound + 1, limit: part.upperBound).text : types.last ?? "_"
            types.append(type)
            if let visible { bind(part.lowerBound, as: .parameter, visible: visible, type: type) }
        }
        return types.reversed()
    }

    private func isNamedParameter(_ part: Range<Int>) -> Bool {
        let first = part.lowerBound
        guard part.count > 1, list.isIdentifier(first), !list.isAt(first + 1, ".") else { return false }
        // `items []T` and `grid [3]int` name a parameter, and `List[int]` is a type.
        let isInstance = list.isAt(first + 1, "[") && !list.isAt(first + 2, "]")
            && list.close(of: first + 1, limit: part.upperBound) == part.upperBound - 1
        return !isInstance
    }

    // MARK: - Type parameters

    /// What is between the brackets of `[T any]`. `[4]int` and `[N]int` are arrays.
    func typeParameterRange(at index: Int, limit: Int) -> Range<Int>? {
        guard list.isAt(index, "["), list.isIdentifier(index + 1) else { return nil }
        let close = list.close(of: index, limit: limit)
        guard close > index + 2, close < limit else { return nil }
        let second = list.text(index + 2)
        let isDeclaration = list.isIdentifier(index + 2) || list.kind(index + 2) == .keyword || [",", "~", "[", "*"].contains(second)
        return isDeclaration ? index + 1..<close : nil
    }

    mutating func readTypeParameters(_ range: Range<Int>?, of offset: Int, visible: Range<Int>) {
        guard let range else { return }
        var constraint: String?
        var names: [String] = []
        for part in list.splitAtCommas(range).reversed() {
            if part.count > 1 {
                let type = parseType(at: part.lowerBound + 1, limit: part.upperBound)
                _ = readUnion(type.end..<max(type.end, part.upperBound))
                constraint = type.end == part.upperBound ? type.text : nil
            }
            bind(part.lowerBound, as: .typeParameter, visible: visible, type: constraint)
            names.append(list.text(part.lowerBound))
        }
        facts.typeParameters[offset] = names.reversed()
    }
}
