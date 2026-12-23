import Foundation

// Functions, classes and type aliases.
extension PythonIndexer {
    private static let enumBases: Set<String> = ["Enum", "Flag", "IntEnum", "IntFlag", "ReprEnum", "StrEnum"]
    private static let recordBases: Set<String> = ["NamedTuple", "TypedDict"]
    private static let propertyDecorators: Set<String> = ["abstractproperty", "cached_property", "property"]
    private static let accessorSuffixes: Set<String> = ["deleter", "getter", "setter"]

    // MARK: - Functions

    mutating func readFunction(_ tokens: [PythonToken], isAsync: Bool) {
        guard tokens.count > 1, tokens[1].kind == .identifier else { return }
        let name = tokens[1]
        let qualifiedName = qualify(name.text)
        let isMethod = scope.kind == .class
        let decoratorNames = decorators.map(\.name)

        var cursor = 2
        let typeParameters = readTypeParameters(tokens, at: &cursor)
        guard cursor < tokens.count, tokens[cursor].isPunctuation("(") else { return }
        let close = tokens.matchingClose(from: cursor)
        let colon = headerEnd(of: tokens, from: close)

        // A property's setter and deleter share the getter's name: the getter is the declaration.
        let isAccessor = isMethod && decoratorNames.contains { name in
            name.contains(".") && Self.accessorSuffixes.contains(SymbolTable.baseName(of: name))
        }
        if !isAccessor {
            declareDefinition(PendingDeclaration(
                name: name.text, qualifiedName: qualifiedName, kind: functionKind(name.text, isMethod: isMethod),
                range: name.range, enclosingSymbol: enclosingSymbol,
                signature: (isAsync ? "async " : "") + sourceText(of: Array(tokens[..<colon])),
                modifiers: (isAsync ? ["async"] : []) + decorators.map(\.text)
            ))
        }

        // Defaults and annotations are evaluated where the function is defined, so they are read in its scope.
        let parameters = tokens.splitAtCommas(from: cursor + 1, to: close).map {
            readParameter($0, of: qualifiedName)
        }
        if colon > close + 1, tokens[close + 1].isPunctuation("->") {
            readExpression(Array(tokens[(close + 2)..<colon]), as: .typeReference)
        }

        var function = Scope(kind: .function, qualifiedName: qualifiedName, headerIndent: lineIndent)
        if isMethod, !decoratorNames.contains("staticmethod") { function.receiver = parameters.first??.text }
        scopes.append(function)
        for parameter in parameters { bind(parameter, as: .parameter) }
        for parameter in typeParameters { bind(parameter, as: .typeParameter) }
        readBody(Array(tokens.dropFirst(colon + 1)))
    }

    private func functionKind(_ name: String, isMethod: Bool) -> SymbolKind {
        guard isMethod else { return .function }
        if decorators.contains(where: { Self.propertyDecorators.contains(SymbolTable.baseName(of: $0.name)) }) {
            return .property
        }
        return name == "__init__" ? .initializer : .method
    }

    /// Reads one parameter's annotation and default, and returns its name. `*` and `/` alone have none.
    private mutating func readParameter(_ part: [PythonToken], of function: String) -> PythonToken? {
        let tokens = Array(part.drop { ["*", "**", "/"].contains($0.text) })
        guard let name = tokens.first, name.isNameLike else { return nil }
        let equals = tokens.indices.first { tokens[$0].isPunctuation("=") && tokens[..<$0].bracketDepth == 0 } ?? tokens.count
        if tokens.count > 1, tokens[1].isPunctuation(":") {
            let annotation = Array(tokens[2..<max(2, equals)])
            readExpression(annotation, as: .typeReference)
            addValueHint(annotatedType(annotation), name: name, scope: function)
        }
        readExpression(Array(tokens.dropFirst(equals + 1)))
        return name
    }

    private mutating func bind(_ parameter: PythonToken?, as kind: PythonBinding.Kind) {
        guard let parameter else { return }
        bindings.append(PythonBinding(
            name: parameter.text, kind: kind, range: parameter.range, scope: scope.qualifiedName
        ))
    }

    // MARK: - Classes

    mutating func readClass(_ tokens: [PythonToken]) {
        guard tokens.count > 1, tokens[1].kind == .identifier else { return }
        let name = tokens[1]
        let qualifiedName = qualify(name.text)
        var cursor = 2
        let typeParameters = readTypeParameters(tokens, at: &cursor)
        var bases: [String] = []
        if cursor < tokens.count, tokens[cursor].isPunctuation("(") {
            let close = tokens.matchingClose(from: cursor)
            bases = tokens.splitAtCommas(from: cursor + 1, to: close).compactMap { readBase($0) }
            cursor = close
        }
        let colon = headerEnd(of: tokens, from: cursor)
        let kind = classKind(bases: bases)
        declareDefinition(PendingDeclaration(
            name: name.text, qualifiedName: qualifiedName, kind: kind, range: name.range, enclosingSymbol: enclosingSymbol,
            signature: sourceText(of: Array(tokens[..<colon])), conformances: bases, modifiers: decorators.map(\.text)
        ))
        scopes.append(Scope(
            kind: .class, qualifiedName: qualifiedName, headerIndent: lineIndent, isEnum: kind == .enum
        ))
        for parameter in typeParameters { bind(parameter, as: .typeParameter) }
        readBody(Array(tokens.dropFirst(colon + 1)))
    }

    /// Reads one item of a class's argument list, and returns its name unless it is a keyword such as
    /// `metaclass=`.
    private mutating func readBase(_ part: [PythonToken]) -> String? {
        if part.count > 2, part[0].kind == .identifier, part[1].isPunctuation("=") {
            readExpression(Array(part[2...]))
            return nil
        }
        let base = Array(part.drop { ["*", "**"].contains($0.text) })
        readExpression(base, as: .typeReference)
        return base.dottedName.isEmpty ? nil : base.dottedName
    }

    private func classKind(bases: [String]) -> SymbolKind {
        let names = Set(bases.map { $0.split(separator: ".").last.map(String.init) ?? $0 })
        if !names.isDisjoint(with: Self.enumBases) { return .enum }
        if names.contains("Protocol") { return .protocol }
        let isDataclass = decorators.contains { SymbolTable.baseName(of: $0.name) == "dataclass" }
        return isDataclass || !names.isDisjoint(with: Self.recordBases) ? .struct : .class
    }

    // MARK: - Shared by both

    private mutating func declareDefinition(_ declaration: PendingDeclaration) {
        declarations.append(declaration)
        for site in decoratorCallSites { callSites[site].decorates = declaration.qualifiedName }
        awaitingDocstring = (declarations.count - 1, lineIndent)
    }

    /// The index of the colon that ends a definition's header, or the end of the line.
    private func headerEnd(of tokens: [PythonToken], from start: Int) -> Int {
        let rest = Array(tokens[min(start, tokens.count)...])
        return rest.firstTopLevel { $0.isPunctuation(":") }.map { $0 + start } ?? tokens.count
    }

    /// Reads a body on the same line as its header, where a lone string is the docstring.
    private mutating func readBody(_ body: [PythonToken]) {
        guard !body.isEmpty else { return }
        if let text = body.stringValue, let awaiting = awaitingDocstring {
            declarations[awaiting.declaration].documentation = Self.cleaned(text)
            awaitingDocstring = nil
            return
        }
        awaitingDocstring = nil
        for statement in body.statements { readStatement(statement) }
    }

    /// Reads a type parameter list such as `[T: Base, *Ts, **P]` and moves past it. Returns the names it binds.
    private mutating func readTypeParameters(_ tokens: [PythonToken], at cursor: inout Int) -> [PythonToken] {
        guard cursor < tokens.count, tokens[cursor].isPunctuation("[") else { return [] }
        let close = tokens.matchingClose(from: cursor)
        let parts = tokens.splitAtCommas(from: cursor + 1, to: close)
        for part in parts {
            if let colon = part.firstIndex(where: { $0.isPunctuation(":") }) {
                readExpression(Array(part[(colon + 1)...]), as: .typeReference)
            }
        }
        cursor = close + 1
        return parts.compactMap { part in part.first { $0.kind == .identifier } }
    }

    // MARK: - Type aliases

    /// `type Name[T] = ...`.
    mutating func readTypeAlias(_ tokens: [PythonToken]) {
        guard tokens.count > 2, tokens[1].kind == .identifier else {
            readAssignment(tokens)
            return
        }
        var cursor = 2
        _ = readTypeParameters(tokens, at: &cursor)
        if let equals = tokens[min(cursor, tokens.count)...].firstIndex(where: { $0.isPunctuation("=") }) {
            readExpression(Array(tokens[(equals + 1)...]), as: .typeReference)
        }
        declareVariable(tokens[1], as: .typeAlias, signature: sourceText(of: tokens))
    }
}
