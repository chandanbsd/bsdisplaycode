import Foundation

// Names, calls and literals inside expressions.
extension PythonIndexer {
    /// Records what an expression reads and the names it binds on the way.
    ///
    /// - Parameter kind: The kind of its plain names, such as `.typeReference` for an annotation. A call is
    ///   always recorded as a call.
    mutating func readExpression(_ tokens: [PythonToken], as kind: ReferenceKind? = nil) {
        guard !tokens.isEmpty else { return }
        let pairs = tokens.bracketPairs
        var bound = bindComprehensionTargets(in: tokens, pairs: pairs)
        bound.formUnion(bindLambdaParameters(in: tokens))
        bound.formUnion(bindWalrusTargets(in: tokens))
        bound.formUnion(Self.keywordArgumentNames(in: tokens))
        for index in tokens.indices where tokens[index].kind == .identifier && !bound.contains(index) {
            references.append(reference(at: index, in: tokens, as: kind))
        }
        recordCallSites(in: tokens, pairs: pairs)
    }

    // MARK: - Names bound inside an expression

    private mutating func bind(_ name: PythonToken, as kind: PythonBinding.Kind, validFrom start: Int, to end: Int) {
        bindings.append(PythonBinding(
            name: name.text, kind: kind, range: name.range, scope: scope.qualifiedName, validFrom: start, validTo: end
        ))
    }

    /// `[x for x in values]`: `x` is visible inside its brackets only.
    private mutating func bindComprehensionTargets(in tokens: [PythonToken], pairs: [Int: Int]) -> Set<Int> {
        var bound: Set<Int> = []
        for (open, close) in pairs.sorted(by: { $0.key < $1.key }) {
            var depth = 0
            for index in open + 1..<close {
                if tokens[index].opensBracket { depth += 1 }
                if tokens[index].closesBracket { depth -= 1 }
                guard depth == 0, tokens[index].kind == .controlKeyword, tokens[index].text == "for" else { continue }
                for target in Self.comprehensionTargets(in: tokens, after: index, before: close) {
                    bound.insert(target)
                    bind(tokens[target], as: .comprehension, validFrom: tokens[open].range.offset,
                         to: tokens[close].range.offset + 1)
                }
            }
        }
        return bound
    }

    /// Plain names between `for` and its `in`. `for a.b in` and `for a[0] in` assign to something that exists.
    private static func comprehensionTargets(in tokens: [PythonToken], after start: Int, before close: Int) -> [Int] {
        let end = (start + 1..<close).first {
            tokens[$0].isKeyword("in") && tokens[start..<$0].bracketDepth == 0
        } ?? close
        return (start + 1..<end).filter { index in
            tokens[index].kind == .identifier && !tokens[index - 1].isPunctuation(".")
                && ![".", "(", "["].contains(tokens[index + 1].text)
        }
    }

    /// `lambda x: x + 1`: `x` is visible in the lambda only, which ends at a comma or its enclosing bracket.
    private mutating func bindLambdaParameters(in tokens: [PythonToken]) -> Set<Int> {
        var bound: Set<Int> = []
        for start in tokens.indices where tokens[start].isKeyword("lambda") {
            let colon = (start + 1..<tokens.count).first {
                tokens[$0].isPunctuation(":") && tokens[start..<$0].bracketDepth == 0
            } ?? tokens.count
            var depth = 0
            let end = tokens.indices.dropFirst(colon + 1).first { index in
                if depth == 0, tokens[index].closesBracket || tokens[index].isPunctuation(",") { return true }
                if tokens[index].opensBracket { depth += 1 }
                if tokens[index].closesBracket { depth -= 1 }
                return false
            }
            let endOffset = end.map { tokens[$0].range.offset } ?? tokens.last.map { $0.range.end } ?? 0
            for part in tokens.splitAtCommas(from: start + 1, to: colon) {
                guard let name = part.first(where: { !$0.isPunctuation("*") && !$0.isPunctuation("**") }),
                      name.kind == .identifier, let index = tokens.firstIndex(where: { $0.range == name.range })
                else { continue }
                bound.insert(index)
                bind(name, as: .lambdaParameter, validFrom: tokens[start].range.offset, to: endOffset)
            }
        }
        return bound
    }

    /// `(n := len(a))` binds `n` in the enclosing scope.
    private mutating func bindWalrusTargets(in tokens: [PythonToken]) -> Set<Int> {
        let targets = tokens.indices.dropLast().filter {
            tokens[$0].kind == .identifier && tokens[$0 + 1].isPunctuation(":=")
        }
        for target in targets { bindName(tokens[target], as: .walrus) }
        return Set(targets)
    }

    /// The `name` of `f(name=value)`, which belongs to the function called and is not a name read here.
    private static func keywordArgumentNames(in tokens: [PythonToken]) -> Set<Int> {
        var names: Set<Int> = []
        var open: [Int] = []
        for (index, token) in tokens.enumerated() {
            if token.opensBracket { open.append(index) }
            if token.closesBracket { _ = open.popLast() }
            guard token.kind == .identifier, index + 1 < tokens.count, tokens[index + 1].isPunctuation("="),
                  let bracket = open.last, tokens[bracket].text == "(",
                  tokens[index - 1].isPunctuation("(") || tokens[index - 1].isPunctuation(",") else { continue }
            names.insert(index)
        }
        return names
    }

    // MARK: - References

    func reference(at index: Int, in tokens: [PythonToken], as kind: ReferenceKind? = nil) -> SymbolReference {
        let qualifier = Self.qualifier(before: index, in: tokens)
        let isCall = index + 1 < tokens.count && tokens[index + 1].isPunctuation("(")
        return SymbolReference(
            name: tokens[index].text, filePath: path, range: tokens[index].range, enclosingSymbol: enclosingSymbol,
            kind: isCall ? .call : kind ?? (qualifier == nil ? .identifier : .memberAccess), qualifier: qualifier
        )
    }

    /// The dotted names before a member, such as `a.b` for `c` in `a.b.c`. A receiver that is a call, subscript
    /// or literal has no name the resolver can follow.
    private static func qualifier(before index: Int, in tokens: [PythonToken]) -> String? {
        var names: [String] = []
        var dot = index - 1
        while dot >= 0, tokens[dot].isPunctuation(".") {
            guard dot > 0, tokens[dot - 1].isNameLike else { return unknownReceiver }
            names.append(tokens[dot - 1].text)
            dot -= 2
        }
        return names.isEmpty ? nil : names.reversed().joined(separator: ".")
    }

    // MARK: - Call sites

    /// Records each call that passes a plain string, with the string and name arguments it passes.
    private mutating func recordCallSites(in tokens: [PythonToken], pairs: [Int: Int]) {
        for index in tokens.indices.dropLast() where tokens[index].kind == .identifier {
            guard tokens[index + 1].isPunctuation("("), let close = pairs[index + 1] else { continue }
            let parts = tokens.splitAtCommas(from: index + 2, to: close)
            let arguments = parts.enumerated().compactMap { position, part in Self.callArgument(part, at: position) }
            guard arguments.contains(where: { $0.kind != .name }) else { continue }
            let qualifier = Self.qualifier(before: index, in: tokens).flatMap { $0 == Self.unknownReceiver ? nil : $0 }
            callSites.append(CallSite(
                callee: [qualifier, tokens[index].text].compactMap { $0 }.joined(separator: "."),
                calleeRange: tokens[index].range, scope: scope.qualifiedName, arguments: arguments,
                argumentCount: parts.count
            ))
        }
    }

    /// A plain string, a list of plain strings or a dotted name. Any other argument tells a rule nothing.
    private static func callArgument(_ part: [PythonToken], at position: Int) -> CallArgument? {
        let hasLabel = part.count > 2 && part[0].kind == .identifier && part[1].isPunctuation("=")
        let tokens = hasLabel ? Array(part.dropFirst(2)) : part
        guard let first = tokens.first, let last = tokens.last else { return nil }
        let label = hasLabel ? part[0].text : nil
        let whole = SourceRange(
            offset: first.range.offset, length: last.range.end - first.range.offset, line: first.range.line,
            column: first.range.column
        )
        if let text = tokens.stringValue {
            return CallArgument(index: position, label: label, kind: .string, value: text, range: whole)
        }
        if first.isPunctuation("[") || first.isPunctuation("("), tokens.matchingClose(from: 0) == tokens.count - 1 {
            let items = tokens.splitAtCommas(from: 1, to: tokens.count - 1).map(\.stringValue)
            guard !items.isEmpty, !items.contains(nil) else { return nil }
            return CallArgument(
                index: position, label: label, kind: .stringList, value: items.compactMap { $0 }.joined(separator: ","),
                range: whole
            )
        }
        return nameArgument(tokens, label: label, at: position)
    }

    /// `views.orders`, or a call such as `OrderView.as_view()`, which is named by its callee.
    private static func nameArgument(_ tokens: [PythonToken], label: String?, at position: Int) -> CallArgument? {
        var names: [PythonToken] = []
        var index = 0
        while index < tokens.count, tokens[index].isNameLike {
            names.append(tokens[index])
            index += 1
            guard index + 1 < tokens.count, tokens[index].isPunctuation("."), tokens[index + 1].isNameLike else { break }
            index += 1
        }
        guard let last = names.last else { return nil }
        let isWholeCall = index < tokens.count && tokens[index].isPunctuation("(")
            && tokens.matchingClose(from: index) == tokens.count - 1
        guard index == tokens.count || isWholeCall else { return nil }
        return CallArgument(
            index: position, label: label, kind: .name, value: names.map(\.text).joined(separator: "."),
            range: last.range, segments: names.map(\.range)
        )
    }

    // MARK: - Annotations

    /// The dotted class name in an annotation: `Foo`, `"Foo"`, `Foo | None` or `Optional[Foo]`.
    func annotatedType(_ annotation: [PythonToken]) -> String? {
        if annotation.count == 1, annotation[0].isPlainString {
            let name = annotation[0].stringContents
            return !name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." } ? name : nil
        }
        if annotation.contains(where: { $0.isPunctuation("|") }) {
            let types = annotation.split { $0.isPunctuation("|") }.filter { $0.map(\.text) != ["None"] }
            return types.count == 1 ? annotatedType(Array(types[0])) : nil
        }
        if annotation.count >= 4, annotation[0].text == "Optional", annotation[1].isPunctuation("["),
           annotation.matchingClose(from: 1) == annotation.count - 1 {
            return annotatedType(Array(annotation[2..<(annotation.count - 1)]))
        }
        let name = annotation.dottedName
        let isWholeAnnotation = !name.isEmpty && name.split(separator: ".").count * 2 - 1 == annotation.count
        return isWholeAnnotation ? name : nil
    }
}
