import Foundation

// Paths, written types and type parameters.
extension RustIndexer {
    struct Path {
        /// Names joined by `::`, without generic arguments.
        let text: String
        /// The generic arguments of the last name, as type text.
        var arguments: [String] = []
        /// The index after the path.
        let end: Int
        /// The index of its last name.
        let last: Int
    }

    // MARK: - Paths

    func isPathStart(_ index: Int) -> Bool {
        switch list.kind(index) {
        case .identifier: true
        case .keyword: ["self", "Self", "super", "crate"].contains(list.text(index))
        case .punctuation: list.isAt(index, "::") || (list.isAt(index, "<") && closeAngle(of: index, limit: list.count) != nil)
        default: false
        }
    }

    /// Reads a path and records a reference for each of its names. `kind` is that of the last name, unless what
    /// follows makes it a call or a macro.
    mutating func readPath(at start: Int, limit: Int, as kind: ReferenceKind) -> Path {
        var names: [String] = []
        var arguments: [String] = []
        var index = start
        var last = start
        if list.isAt(index, "<"), let close = closeAngle(of: index, limit: limit) {
            // `<Order as Summary>::describe` names a member of the trait.
            let separator = list.firstIndex(in: index + 1..<close) { list.isAt($0, "as") }
            let type = readType(index + 1..<(separator ?? close))
            let trait = separator.map { readType($0 + 1..<close) }
            names = String((trait ?? type).prefix { $0 != "<" }).components(separatedBy: "::")
            index = close + 1
        }
        while index < limit {
            if list.isAt(index, "::") {
                if names.isEmpty { names = [""] }
                index += 1
            } else if list.isAt(index, "<"), !names.isEmpty, let close = closeAngle(of: index, limit: limit),
                      list.isAt(index - 1, "::") || kind == .typeReference {
                arguments = readArguments(ofType: index + 1..<close)
                index = close + 1
                guard list.isAt(index, "::") else { break }
            } else if isPathName(index), names.isEmpty || list.isAt(index - 1, "::") {
                arguments = []
                if list.isIdentifier(index) || list.isAt(index, "Self") {
                    // A name that another follows is a module or a type.
                    let isLast = !list.isAt(index + 1, "::") || list.isAt(index + 2, "<")
                    refer(
                        to: index, as: isLast ? self.kind(at: index, or: kind) : .typeReference,
                        qualifier: names.isEmpty ? nil : names == [""] ? "::" : names.joined(separator: "::")
                    )
                }
                names.append(list.text(index))
                last = index
                index += 1
            } else {
                break
            }
        }
        return Path(text: names.joined(separator: "::"), arguments: arguments, end: max(index, start + 1), last: last)
    }

    private func isPathName(_ index: Int) -> Bool {
        list.isIdentifier(index) || ["self", "Self", "super", "crate"].contains(list.text(index)) && list.kind(index) == .keyword
    }

    /// What the token after a name says about its use: `name(`, `name::<T>(` or `name!`.
    private func kind(at index: Int, or kind: ReferenceKind) -> ReferenceKind {
        var next = index + 1
        if list.isAt(next, "::"), list.isAt(next + 1, "<"), let close = closeAngle(of: next + 1, limit: list.count) {
            next = close + 1
        }
        if kind == .typeReference || kind == .macroUse { return kind }
        if list.isAt(next, "(") { return .call }
        return list.isAt(next, "!") && list.isOpenBracket(next + 1) ? .macroUse : kind
    }

    // MARK: - Types

    /// The `>` that closes the `<` at `index`, or `nil` when it is a comparison.
    func closeAngle(of index: Int, limit: Int) -> Int? {
        var depth = 0
        var cursor = index
        while cursor < limit {
            if list.isAt(cursor, "<") {
                depth += 1
            } else if list.isAt(cursor, ">") {
                depth -= 1
                if depth == 0 { return cursor }
            } else if list.isOpenBracket(cursor) {
                cursor = list.close(of: cursor, limit: limit)
            } else if [";", "&&", "||", "{", "}", ")", "]"].contains(where: { list.isAt(cursor, $0) }) {
                return nil
            }
            cursor += 1
        }
        return nil
    }

    /// The parts between commas that are outside any bracket, counting `<` as one.
    func splitTypes(_ range: Range<Int>, at separator: String = ",") -> [Range<Int>] {
        var parts: [Range<Int>] = []
        var start = range.lowerBound
        var index = start
        while index < range.upperBound {
            if list.isAt(index, separator) {
                if index > start { parts.append(start..<index) }
                start = index + 1
            } else if list.isOpenBracket(index) {
                index = list.close(of: index, limit: range.upperBound)
            } else if list.isAt(index, "<"), let close = closeAngle(of: index, limit: range.upperBound) {
                index = close
            }
            index += 1
        }
        if start < range.upperBound { parts.append(start..<range.upperBound) }
        return parts
    }

    /// Records the references in a type and returns it as `RustTypeText` reads it. A part that text cannot hold,
    /// such as a function pointer, is written as `_`.
    @discardableResult
    mutating func readType(_ range: Range<Int>) -> String {
        guard !stack.isLow else { return "" }
        var parts: [String] = []
        var index = range.lowerBound
        while index < range.upperBound {
            if list.isAt(index, "("), !list.isAt(index + 1, ")") {
                let close = list.close(of: index, limit: range.upperBound)
                let inner = index + 1..<max(close, index + 1)
                let items = splitTypes(inner).map { readType($0) }
                let isTuple = items.count > 1 || list.isAt(close - 1, ",")
                parts.append(isTuple ? "(\(items.map { $0.isEmpty ? "_" : $0 }.joined(separator: ",")))" : items.first ?? "")
                index = close + 1
            } else if list.isAt(index, "[") {
                let close = list.close(of: index, limit: range.upperBound)
                let inner = index + 1..<max(close, index + 1)
                let semicolon = list.firstIndex(in: inner) { list.isAt($0, ";") } ?? inner.upperBound
                parts.append("[\(readType(inner.lowerBound..<semicolon))]")
                if semicolon < inner.upperBound { readExpression(semicolon + 1..<inner.upperBound) }
                index = close + 1
            } else if list.isAt(index, "for"), list.isAt(index + 1, "<") {
                index = (closeAngle(of: index + 1, limit: range.upperBound) ?? index + 1) + 1
            } else if list.isAt(index, "?") {
                // `?Sized` only removes a bound.
                index += 2
            } else if isPathStart(index) {
                let path = readPath(at: index, limit: range.upperBound, as: .typeReference)
                parts.append(path.arguments.isEmpty ? path.text : "\(path.text)<\(path.arguments.joined(separator: ","))>")
                index = path.end
                index = readFunctionTraitSignature(at: index, limit: range.upperBound)
            } else if list.isAt(index, "fn") {
                parts.append("_")
                index = readFunctionTraitSignature(at: index + 1, limit: range.upperBound)
            } else {
                index += 1
            }
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "+")
    }

    /// The `(A) -> B` of `Fn(A) -> B` and `fn(A) -> B`, which only its references matter of.
    private mutating func readFunctionTraitSignature(at index: Int, limit: Int) -> Int {
        guard list.isAt(index, "("), index < limit else { return index }
        let close = list.close(of: index, limit: limit)
        for part in splitTypes(index + 1..<max(close, index + 1)) { readType(part) }
        guard list.isAt(close + 1, "->") else { return close + 1 }
        let end = splitTypes(close + 2..<max(limit, close + 2), at: "+").first?.upperBound ?? limit
        readType(close + 2..<max(end, close + 2))
        return max(end, close + 2)
    }

    /// The generic arguments between `<` and `>`, with `_` for a constant. Lifetimes are left out.
    private mutating func readArguments(ofType range: Range<Int>) -> [String] {
        splitTypes(range).compactMap { part in
            guard let first = part.first, !(part.count == 1 && list.kind(first) == .lifetime) else { return nil }
            if list.isIdentifier(first), list.isAt(first + 1, "=") {
                return "\(list.text(first))=\(readType(first + 2..<part.upperBound))"
            }
            let text = readType(part)
            return text.isEmpty ? "_" : text
        }
    }

    /// The name that a type is known by: `Order` in `&shop::Order<T>`.
    func nameIndex(ofType range: Range<Int>) -> Int? {
        var index = range.lowerBound
        var name: Int?
        while index < range.upperBound {
            if list.isAt(index, "<"), let close = closeAngle(of: index, limit: range.upperBound) {
                index = close + 1
                continue
            }
            if list.isIdentifier(index) || list.isAt(index, "Self") { name = index }
            index += 1
        }
        return name
    }

    // MARK: - Type parameters

    /// What is between the `<` at `index` and its `>`.
    func genericsRange(at index: Int, limit: Int) -> Range<Int>? {
        guard list.isAt(index, "<"), let close = closeAngle(of: index, limit: limit) else { return nil }
        return index + 1..<close
    }

    /// The `where` clause in an item's header, from the word itself.
    func whereClause(in range: Range<Int>) -> Range<Int>? {
        list.firstIndex(in: range) { list.isAt($0, "where") }.map { $0..<range.upperBound }
    }

    /// Reads `<T: Bound, const N: usize>` and `where T: Bound`, and returns the names of the type parameters.
    @discardableResult
    mutating func readGenerics(
        _ generics: Range<Int>?, where clause: Range<Int>?, of declaration: SymbolDeclaration?, visible: Range<Int>
    ) -> [String] {
        // The parameters are bound first, so the bounds that mention them can be followed.
        var bounds: [String: [String]] = [:]
        if let clause {
            for part in splitTypes(clause.lowerBound + 1..<clause.upperBound) {
                guard let colon = list.firstIndex(in: part, where: { list.isAt($0, ":") }) else { continue }
                readType(part.lowerBound..<colon)
                let text = readType(colon + 1..<part.upperBound)
                if colon == part.lowerBound + 1 { bounds[list.text(part.lowerBound), default: []].append(text) }
            }
        }
        var names: [String] = []
        for part in splitTypes(generics ?? 0..<0) {
            var name = part.lowerBound
            while list.isAt(name, "#"), list.isAt(name + 1, "[") { name = list.close(of: name + 1, limit: part.upperBound) + 1 }
            guard name < part.upperBound, list.kind(name) != .lifetime else { continue }
            let equals = list.firstIndex(in: part) { list.isAt($0, "=") } ?? part.upperBound
            if equals < part.upperBound { readType(equals + 1..<part.upperBound) }
            if list.isAt(name, "const") {
                let type = list.isAt(name + 2, ":") ? readType(name + 3..<max(equals, name + 3)) : nil
                if list.isIdentifier(name + 1) { bind(name + 1, as: .variable, visible: visible, type: type) }
                names.append(list.text(name + 1))
            } else if list.isIdentifier(name) {
                let written = list.isAt(name + 1, ":") ? [readType(name + 2..<max(equals, name + 2))] : []
                let all = (written + (bounds[list.text(name)] ?? [])).filter { !$0.isEmpty }
                bind(name, as: .typeParameter, visible: visible, type: all.joined(separator: "+"))
                names.append(list.text(name))
            }
        }
        if let declaration, !names.isEmpty { facts.typeParameters[declaration.range.offset] = names }
        return names
    }
}
