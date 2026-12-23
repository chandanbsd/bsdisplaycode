import Foundation

// Statements that bind names: loops, `with`, `except`, `case` and assignments.
extension PythonIndexer {
    private static let maxStringConstants = 500
    private static let augmentedAssignments: Set<String> = [
        "%=", "&=", "**=", "*=", "+=", "-=", "//=", "/=", "<<=", ">>=", "@=", "^=", "|=",
    ]

    // MARK: - Loops, contexts and patterns

    /// `for target in values`.
    mutating func readForHeader(_ header: [PythonToken]) {
        guard let keyword = header.firstTopLevel({ $0.isKeyword("in") }) else {
            readExpression(header)
            return
        }
        bindTarget(Array(header[..<keyword]), as: .loopTarget)
        readExpression(Array(header[(keyword + 1)...]))
    }

    /// `with a as b, c as (d, e)` and `except E as e`: targets after `as` are bound, and the rest is read.
    mutating func readTargets(in header: [PythonToken], as kind: PythonBinding.Kind) {
        var expression: [PythonToken] = []
        var index = 0
        while index < header.count {
            // The items of a `with` may share one pair of parentheses, so `as` can be one bracket deep.
            guard header[index].isKeyword("as"), header[..<index].bracketDepth <= 1 else {
                expression.append(header[index])
                index += 1
                continue
            }
            let end = Self.targetEnd(in: header, from: index + 1)
            bindTarget(Array(header[(index + 1)..<end]), as: kind)
            index = end
        }
        readExpression(expression)
    }

    /// The end of the target that starts at `start`: a comma or a closing bracket that it did not open.
    private static func targetEnd(in tokens: [PythonToken], from start: Int) -> Int {
        var depth = 0
        for index in start..<tokens.count {
            if depth == 0, tokens[index].closesBracket || tokens[index].isPunctuation(",") { return index }
            if tokens[index].opensBracket { depth += 1 }
            if tokens[index].closesBracket { depth -= 1 }
        }
        return tokens.count
    }

    /// `case Point(x=a) if a > 0`: plain names capture, dotted and called names refer to something.
    mutating func readPattern(_ header: [PythonToken]) {
        let end = header.firstTopLevel { $0.kind == .controlKeyword && $0.text == "if" } ?? header.count
        readExpression(Array(header.dropFirst(end + 1)))
        let pattern = Array(header[..<end])
        for (index, token) in pattern.enumerated() where token.kind == .identifier {
            let previous = index > 0 ? pattern[index - 1].text : ""
            let next = index + 1 < pattern.count ? pattern[index + 1].text : ""
            if previous == "." || next == "." || next == "(" {
                references.append(reference(at: index, in: pattern))
            } else if next != "=", token.text != "_" {
                // In `x=a`, `x` names an attribute, and `_` matches anything.
                bindName(token, as: .capture)
            }
        }
    }

    // MARK: - Assignments

    /// An assignment, an annotated declaration, or an expression on its own.
    mutating func readAssignment(_ tokens: [PythonToken]) {
        var equals: [Int] = []
        var colon: Int?
        var isAugmented = false
        for index in tokens.topLevelIndices where tokens[index].kind == .punctuation {
            switch tokens[index].text {
            case "=": equals.append(index)
            case ":" where colon == nil && equals.isEmpty: colon = index
            case let symbol where Self.augmentedAssignments.contains(symbol): isAugmented = true
            default: break
            }
        }

        if !isAugmented, let colon, colon > 0 {
            readAnnotatedAssignment(tokens, colon: colon, equals: equals.first)
        } else if !isAugmented, let last = equals.last {
            let value = Array(tokens[(last + 1)...])
            readExpression(value)
            var start = 0
            for end in equals {
                let target = Array(tokens[start..<end])
                exportNames(target: target, value: value)
                bindTarget(target, as: .variable, value: AssignedValue(type: value.calledName, text: value.stringValue))
                start = end + 1
            }
        } else {
            readExpression(tokens)
        }
    }

    /// `target: annotation`, optionally followed by `= value`.
    private mutating func readAnnotatedAssignment(_ tokens: [PythonToken], colon: Int, equals: Int?) {
        let target = Array(tokens[..<colon])
        let annotation = Array(tokens[(colon + 1)..<(equals ?? tokens.count)])
        let value = equals.map { Array(tokens[($0 + 1)...]) } ?? []
        readExpression(annotation, as: .typeReference)
        readExpression(value)
        exportNames(target: target, value: value)
        bindTarget(target, as: .variable, value: AssignedValue(
            type: annotatedType(annotation) ?? value.calledName, text: value.stringValue,
            isTypeAlias: annotation.contains { $0.text == "TypeAlias" }
        ))
    }

    /// Records the names a module lists in `__all__`.
    private mutating func exportNames(target: [PythonToken], value: [PythonToken]) {
        guard scope.kind == .module, target.count == 1, target[0].text == "__all__", !value.isEmpty else { return }
        exportedNames = (exportedNames ?? []) + value.filter(\.isPlainString).map(\.stringContents)
    }

    // MARK: - Targets

    /// What is known about a value from the way it is written.
    struct AssignedValue {
        /// The dotted name of a class the value may be an instance of.
        var type: String?
        /// The text of a string literal.
        var text: String?
        var isTypeAlias = false
    }

    /// Binds the names an assignment-like target introduces, and reads the rest of it.
    mutating func bindTarget(_ target: [PythonToken], as kind: PythonBinding.Kind, value: AssignedValue = AssignedValue()) {
        let tokens = Array(target.drop { $0.isPunctuation("*") })
        guard let first = tokens.first else { return }

        // `(a, b)`, `[a, b]` and `a, b` bind each part. What each one gets is not known.
        let isGroup = (first.isPunctuation("(") || first.isPunctuation("["))
            && tokens.matchingClose(from: 0) == tokens.count - 1
        let parts = isGroup
            ? tokens.splitAtCommas(from: 1, to: tokens.count - 1) : tokens.splitAtCommas(from: 0, to: tokens.count)
        if isGroup || parts.count > 1 {
            for part in parts { bindTarget(part, as: kind) }
        } else if tokens.count == 1, first.kind == .identifier {
            bindName(first, as: kind, isTypeAlias: value.isTypeAlias)
            if let text = value.text, scope.kind != .function, stringConstants.count < Self.maxStringConstants {
                stringConstants.append(PythonStringConstant(
                    scope: scope.qualifiedName, name: first.text, value: text, range: first.range
                ))
            }
            addValueHint(value.type, name: first, scope: scope.qualifiedName)
        } else {
            if let owner = enclosingClass, tokens.count == 3, first.text == scope.receiver, tokens[1].isPunctuation("."),
               tokens[2].kind == .identifier {
                declareInstanceAttribute(tokens[2], in: owner)
                addValueHint(value.type, name: tokens[2], scope: owner)
            }
            readExpression(tokens)
        }
    }

    mutating func addValueHint(_ type: String?, name: PythonToken, scope: String) {
        guard let type else { return }
        valueHints.append(PythonValueHint(scope: scope, name: name.text, typeName: type, range: name.range))
    }

    /// The class whose method is being read.
    private var enclosingClass: String? {
        guard scope.kind == .function, scopes.count > 1, scopes[scopes.count - 2].kind == .class else { return nil }
        return scopes[scopes.count - 2].qualifiedName
    }

    /// `self.name = value` declares an attribute of the enclosing class, the first time it is written.
    private mutating func declareInstanceAttribute(_ name: PythonToken, in owner: String) {
        let qualifiedName = "\(owner).\(name.text)"
        guard !instanceAttributes.contains(where: { $0.qualifiedName == qualifiedName }) else { return }
        instanceAttributes.append(PendingDeclaration(
            name: name.text, qualifiedName: qualifiedName, kind: .property, range: name.range, enclosingSymbol: owner,
            modifiers: ["instance"]
        ))
    }

    /// Declares an assigned name in a module or class. Any other bound name is only visible to resolution, so
    /// local names do not flood symbol search.
    mutating func bindName(_ name: PythonToken, as kind: PythonBinding.Kind, isTypeAlias: Bool = false) {
        if scope.kind == .function, scope.globals.contains(name.text) { return }
        guard kind == .variable, scope.kind != .function else {
            bindings.append(PythonBinding(name: name.text, kind: kind, range: name.range, scope: scope.qualifiedName))
            return
        }
        let symbolKind: SymbolKind = isTypeAlias ? .typeAlias
            : scope.kind == .module ? .variable : scope.isEnum ? .enumCase : .property
        declareVariable(name, as: symbolKind)
    }

    /// Declares the first binding of a name in the current scope. A later one is a reference to it.
    mutating func declareVariable(_ name: PythonToken, as kind: SymbolKind, signature: String? = nil) {
        guard declaredNames.insert("\(scope.qualifiedName):\(name.text)").inserted else { return }
        declarations.append(PendingDeclaration(
            name: name.text, qualifiedName: qualify(name.text), kind: kind, range: name.range,
            enclosingSymbol: enclosingSymbol, signature: signature
        ))
    }
}
