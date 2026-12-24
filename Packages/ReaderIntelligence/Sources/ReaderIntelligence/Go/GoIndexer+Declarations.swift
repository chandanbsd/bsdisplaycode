import Foundation

// Imports, constants, variables, types and functions.
extension GoIndexer {
    mutating func readFile() {
        var index = 0
        while index < list.count {
            switch list.text(index) {
            case "package" where list.kind(index) == .keyword:
                facts.package = list.text(index + 1)
                index += 2
            case "import" where list.kind(index) == .keyword:
                index = readGroup(at: index, limit: list.count) { indexer, range, _ in indexer.readImport(range) }
            case "func" where list.kind(index) == .keyword:
                index = readFunction(at: index)
            default:
                index = readDeclaration(at: index, limit: list.count) ?? index + 1
            }
        }
    }

    /// Reads `const`, `var` and `type`, at the top of the file or in a function. Returns `nil` for anything else.
    mutating func readDeclaration(at index: Int, limit: Int) -> Int? {
        guard list.kind(index) == .keyword else { return nil }
        switch list.text(index) {
        case "const":
            // A constant without a type or value repeats those of the one before it.
            var previousType: String?
            return readGroup(at: index, limit: limit) { indexer, range, comment in
                previousType = indexer.readVariables(range, isConstant: true, repeating: previousType, comment: comment)
            }
        case "var":
            return readGroup(at: index, limit: limit) { $0.readVariables($1, isConstant: false, repeating: nil, comment: $2) }
        case "type":
            return readGroup(at: index, limit: limit) { $0.readType($1, comment: $2) }
        default: return nil
        }
    }

    /// Reads one item after a keyword, or each of those in parentheses. `read` also gets the index of the token that
    /// the item's documentation stands above.
    private mutating func readGroup(
        at keyword: Int, limit: Int, _ read: (inout GoIndexer, Range<Int>, Int) -> Void
    ) -> Int {
        guard list.isAt(keyword + 1, "(") else {
            let end = statementEnd(from: keyword + 1, limit: limit)
            if keyword + 1 < end { read(&self, keyword + 1..<end, keyword) }
            return end + 1
        }
        let close = list.close(of: keyword + 1, limit: limit)
        var index = keyword + 2
        while index < close {
            let end = statementEnd(from: index, limit: close)
            if index < end { read(&self, index..<end, index) }
            index = end + 1
        }
        return close + 1
    }

    private mutating func readImport(_ range: Range<Int>) {
        let last = range.upperBound - 1
        guard list[last].isGoString else { return }
        let path = list[last].goStringContents
        let alias = range.count > 1 ? list.text(range.lowerBound) : nil
        facts.imports.append(GoFileFacts.Import(path: path, alias: alias))
        references.append(SymbolReference(
            name: path, filePath: self.path, range: list[last].range, kind: .importModule
        ))
    }

    // MARK: - Constants and variables

    /// `a, b Type = value`. Returns the type, which a constant after it can repeat.
    @discardableResult
    private mutating func readVariables(
        _ range: Range<Int>, isConstant: Bool, repeating previous: String?, comment: Int
    ) -> String? {
        var names: [Int] = []
        var index = range.lowerBound
        while index < range.upperBound, list.isIdentifier(index) {
            names.append(index)
            index += 1
            guard list.isAt(index, ",") else { break }
            index += 1
        }
        let equals = list.firstIndex(in: index..<range.upperBound) { list.isAt($0, "=") } ?? range.upperBound
        let hasType = index < equals
        let type = hasType ? parseType(at: index, limit: equals, named: names.first.map { scoped(list.text($0)) }).text
            : equals < range.upperBound ? nil : previous
        let values = equals < range.upperBound ? readExpressions(equals + 1..<range.upperBound) : []
        for (position, name) in names.enumerated() {
            let value = Self.value(at: position, of: values, for: names.count)
            if scope.isEmpty {
                guard list.text(name) != "_" else { continue }
                let declaration = declare(
                    name, as: .variable, signature: range.lowerBound..<equals, comment: comment,
                    modifiers: isConstant ? ["const"] : []
                )
                facts.types[declaration.range.offset] = type
                if type == nil { facts.values[declaration.range.offset] = value }
            } else {
                bind(name, as: .variable, visible: visible(from: range.upperBound), type: type, value: value)
            }
        }
        return type
    }

    /// One of several values, or one of the results of a single call.
    static func value(at position: Int, of values: [String?], for count: Int) -> String? {
        if values.count == count { return values[position] }
        return values.count == 1 ? values[0].map { "\($0)#\(position)" } : nil
    }

    func scoped(_ name: String) -> String { scope.isEmpty ? name : "\(scope).\(name)" }

    // MARK: - Types

    /// `Name[T any] struct { ... }`, `Name = Other` or `Name Other`.
    private mutating func readType(_ range: Range<Int>, comment: Int) {
        let name = range.lowerBound
        guard list.isIdentifier(name) else { return }
        var index = name + 1
        let generics = typeParameterRange(at: index, limit: range.upperBound)
        if let generics { index = generics.upperBound + 1 }
        let isAlias = list.isAt(index, "=")
        if isAlias { index += 1 }
        let kind: SymbolKind = isAlias ? .typeAlias : list.isAt(index, "interface") ? .protocol : .struct
        let isComposite = list.isAt(index, "struct") || list.isAt(index, "interface")
        let position = declarations.count
        let declaration = declare(name, as: kind, signature: name..<(isComposite ? index + 1 : range.upperBound), comment: comment)
        let offset = declaration.range.offset

        let outer = scope
        scope = declaration.qualifiedName
        readTypeParameters(generics, of: offset, visible: list.offset(name)..<list.offset(range.upperBound))
        var embedded: [String] = []
        if isComposite, list.isAt(index + 1, "{") {
            let body = index + 2..<max(list.close(of: index + 1, limit: range.upperBound), index + 2)
            embedded = list.isAt(index, "struct") ? readFields(body) : readMethods(body)
            facts.types[offset] = "struct:\(declaration.qualifiedName)"
        } else if index < range.upperBound {
            facts.types[offset] = parseType(at: index, limit: range.upperBound).text
        }
        scope = outer
        if !embedded.isEmpty { declarations[position] = declaration.embedding(embedded) }
    }

    /// Declares the fields of a struct and returns the types it embeds.
    ///
    /// - Parameter offset: Where the struct's brace is when it has no name to declare the fields under.
    mutating func readFields(_ range: Range<Int>, ofStructAt offset: Int? = nil) -> [String] {
        var embedded: [String] = []
        var index = range.lowerBound
        while index < range.upperBound {
            let end = statementEnd(from: index, limit: range.upperBound)
            defer { index = end + 1 }
            guard index < end else { continue }
            let tag = list[end - 1].isGoString ? end - 1 : nil
            let last = tag ?? end
            var names: [Int] = []
            var cursor = index
            while cursor < last, list.isIdentifier(cursor) {
                names.append(cursor)
                cursor += 1
                guard list.isAt(cursor, ",") else { break }
                cursor += 1
            }
            // `Base`, `*Base` and `pkg.Base` stand for a field named after the type.
            let isEmbedded = names.isEmpty || cursor >= last || list.isAt(cursor, ".")
                || (list.isAt(cursor, "[") && list.close(of: cursor, limit: last) == last - 1 && !list.isAt(cursor + 1, "]"))
            let type = parseType(
                at: isEmbedded ? index : cursor, limit: last,
                named: isEmbedded || offset != nil ? nil : scoped(list.text(names[0]))
            )
            if isEmbedded {
                guard let name = (index..<last).last(where: { list.isIdentifier($0) && $0 < type.nameEnd }) else { continue }
                embedded.append(type.text)
                names = [name]
            }
            if let offset {
                for name in names { bind(name, as: .field, visible: offset..<offset + 1, type: type.text) }
                continue
            }
            let fields = names.map { declare($0, as: .property, signature: index..<last, comment: index) }
            for field in fields { facts.types[field.range.offset] = type.text }
            if let tag, let field = fields.first { readTag(at: tag, of: field) }
        }
        return embedded
    }

    /// Declares the methods of an interface and returns the interfaces it embeds.
    private mutating func readMethods(_ range: Range<Int>) -> [String] {
        var embedded: [String] = []
        var index = range.lowerBound
        while index < range.upperBound {
            let end = statementEnd(from: index, limit: range.upperBound)
            defer { index = end + 1 }
            guard index < end else { continue }
            if list.isIdentifier(index), list.isAt(index + 1, "(") {
                let method = declare(index, as: .method, signature: index..<end, comment: index)
                facts.types[method.range.offset] = parseSignature(at: index + 1, limit: end).text
            } else {
                let type = parseType(at: index, limit: end)
                // `~int | string` lists types and embeds none.
                if type.end == end { embedded.append(type.text) } else { _ = readUnion(type.end..<end) }
            }
        }
        return embedded
    }

    /// `gorm:"foreignKey:OwnerID;references:ID"` inside a field's tag.
    private static let tagEntry = TextPattern(#"([A-Za-z_][A-Za-z0-9_]*):"((?:[^"\\]|\\.)*)""#)
    private static let tagOption = TextPattern(#"([A-Za-z0-9_]+):([^;]+)"#)

    /// Keeps the options of a field tag, whose values can name other fields and tables.
    private mutating func readTag(at index: Int, of field: SymbolDeclaration) {
        let token = list[index]
        let source = token.text as NSString
        func range(_ range: NSRange) -> SourceRange {
            SourceRange(
                offset: token.range.offset + range.location, length: range.length, line: token.range.line,
                column: token.range.column + range.location
            )
        }
        for entry in Self.tagEntry.matches(in: token.text) {
            let value = source.substring(with: entry.range(at: 2))
            let options = Self.tagOption.matches(in: value).enumerated().map { position, option in
                let place = NSRange(location: entry.range(at: 2).location + option.range(at: 2).location, length: option.range(at: 2).length)
                return CallArgument(
                    index: position, label: (value as NSString).substring(with: option.range(at: 1)), kind: .string,
                    value: source.substring(with: place), range: range(place)
                )
            }
            guard !options.isEmpty else { continue }
            facts.callSites.append(CallSite(
                callee: "tag:\(source.substring(with: entry.range(at: 1)))", calleeRange: range(entry.range(at: 1)), scope: scope,
                arguments: options, decorates: field.qualifiedName
            ))
        }
    }

    // MARK: - Functions

    /// `func (r *Type) Name[T any](parameters) results { ... }`.
    private mutating func readFunction(at keyword: Int) -> Int {
        var index = keyword + 1
        var receiver: Range<Int>?
        if list.isAt(index, "("), list.isClosed(index) {
            let close = list.close(of: index, limit: list.count)
            receiver = index + 1..<close
            index = close + 1
        }
        let name = index
        guard list.isIdentifier(name) else { return index }
        index += 1
        let generics = typeParameterRange(at: index, limit: list.count)
        if let generics { index = generics.upperBound + 1 }
        guard list.isAt(index, "("), list.isClosed(index) else { return index + 1 }

        let owner = receiver.flatMap(ownerName)
        let signatureEnd = endOfSignature(at: index, limit: list.count)
        let hasBody = list.isAt(signatureEnd, "{")
        let end = hasBody ? list.close(of: signatureEnd, limit: list.count) : signatureEnd
        let declaration = declare(
            name, as: receiver == nil ? .function : .method, owner: owner, signature: keyword..<signatureEnd, comment: keyword
        )

        let outer = scope
        scope = declaration.qualifiedName
        readingBlock(to: end) { indexer in
            // Parameters belong to the body, so `func set(setter setter)` can name one like its type.
            let body = indexer.list.offset(signatureEnd)..<max(indexer.list.offset(signatureEnd), indexer.list.offset(end))
            let whole = indexer.list.offset(keyword)..<body.upperBound
            if let receiver { indexer.readReceiver(receiver, visible: body, typeParametersVisible: whole) }
            indexer.readTypeParameters(generics, of: declaration.range.offset, visible: whole)
            indexer.facts.types[declaration.range.offset] = indexer.parseSignature(at: index, limit: signatureEnd, visible: body).text
            guard hasBody else { return }
            if let owner { indexer.recordConstant(in: signatureEnd + 1..<end, of: declaration, owner: owner) }
            if indexer.readsBodies { indexer.readStatements(signatureEnd + 1..<max(end, signatureEnd + 1)) }
        }
        scope = outer
        return end + 1
    }

    /// The type a method belongs to: `Page` in `(p *Page[T])`.
    private func ownerName(_ receiver: Range<Int>) -> String? {
        let bracket = list.firstIndex(in: receiver) { list.isAt($0, "[") } ?? receiver.upperBound
        return receiver.prefix { $0 < bracket }.last(where: list.isIdentifier).map(list.text)
    }

    private mutating func readReceiver(
        _ range: Range<Int>, visible: Range<Int>, typeParametersVisible: Range<Int>
    ) {
        let isNamed = range.count > 1 && list.isIdentifier(range.lowerBound) && !list.isAt(range.lowerBound + 1, "[")
        let start = isNamed ? range.lowerBound + 1 : range.lowerBound
        // `Page[T]` names the type's parameters again.
        if let bracket = list.firstIndex(in: range, where: { list.isAt($0, "[") }) {
            for index in bracket + 1..<max(list.close(of: bracket, limit: range.upperBound), bracket + 1) where list.isIdentifier(index) {
                bind(index, as: .typeParameter, visible: typeParametersVisible)
            }
        }
        let type = parseType(at: start, limit: range.upperBound).text
        if isNamed { bind(range.lowerBound, as: .parameter, visible: visible, type: type) }
    }

    /// `func (User) TableName() string { return "users" }`.
    private mutating func recordConstant(in body: Range<Int>, of method: SymbolDeclaration, owner: String) {
        let tokens = body.filter { !list.isAt($0, ";") }
        guard tokens.count == 2, list.isAt(tokens[0], "return"), list[tokens[1]].isGoString else { return }
        facts.stringConstants.append(StringConstant(
            scope: owner, name: method.name, value: list[tokens[1]].goStringContents, range: list[tokens[1]].range
        ))
    }
}

private extension SymbolDeclaration {
    func embedding(_ types: [String]) -> SymbolDeclaration {
        SymbolDeclaration(
            id: id, name: name, qualifiedName: qualifiedName, kind: kind, language: language, filePath: filePath,
            range: range, enclosingSymbol: enclosingSymbol, signature: signature, documentation: documentation,
            conformances: types.map { String($0.drop { $0 == "*" }.prefix { $0 != "[" }) }, modifiers: modifiers
        )
    }
}
