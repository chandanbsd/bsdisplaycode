import Foundation

/// Token-driven Python declaration, reference, docstring and import indexer. It reads source as text and
/// never imports, evaluates or runs anything in it.
///
/// Scopes come from the logical-line indentation reported by `PythonLexer`. Declarations are the names a
/// reader can navigate to: classes, functions, methods, and module-, class- and instance-level
/// variables. Parameters, loop targets, comprehension variables and other local names are recorded as
/// bindings in `PythonFileFacts`, so resolution can follow a local name without flooding symbol search.
public enum PythonIndexer {
    /// `SymbolReference.qualifier` for a member access whose receiver is not a plain name chain,
    /// such as `make().value`. The resolver must not guess the receiver's type.
    public static let unknownReceiver = "?"

    public static func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        var builder = Builder(source: source, path: path)
        builder.run()
        return builder.snapshot(contentHash: contentHash)
    }

    // MARK: - Builder

    private enum ScopeKind { case module, `class`, function }

    private struct Scope {
        let kind: ScopeKind
        let name: String
        let qualified: String
        let headerIndent: Int
        var declarationIndex: Int?
        var receiver: String?
        var isEnum = false
        var globals: Set<String> = []
    }

    private struct PendingDeclaration {
        var name: String
        var qualifiedName: String
        var kind: SymbolKind
        var range: SourceRange
        var enclosing: String?
        var signature: String?
        var documentation: String?
        var conformances: [String]
        var modifiers: [String]
    }

    private struct LogicalLine {
        var tokens: [PythonToken]
        var indent: Int
    }

    private struct Decorator {
        let text: String
        /// The dotted name without call arguments, such as `app.route`.
        let name: String
    }

    private static let enumBases: Set<String> = ["Enum", "IntEnum", "StrEnum", "Flag", "IntFlag", "ReprEnum"]
    private static let propertyDecorators: Set<String> = ["property", "cached_property", "abstractproperty"]
    private static let accessorSuffixes: Set<String> = ["setter", "getter", "deleter"]

    private struct Builder {
        let path: String
        let chars: [UInt16]
        let lines: [LogicalLine]

        var scopes: [Scope] = [Scope(kind: .module, name: "", qualified: "", headerIndent: -1)]
        var declarations: [PendingDeclaration] = []
        var references: [SymbolReference] = []
        var imports: [PythonImport] = []
        var bindings: [PythonBinding] = []
        var valueHints: [PythonValueHint] = []
        var callSites: [PythonCallSite] = []
        var stringConstants: [PythonStringConstant] = []
        var pendingDecoratorSites: [Int] = []
        var topLevelImports: [String] = []
        var declaredNames: Set<String> = []
        var instanceAttributes: [(qualified: String, declaration: PendingDeclaration)] = []
        var decorators: [Decorator] = []
        var allNames: [String]?
        var moduleDocumentation: String?
        var awaitingDocstring: (index: Int, headerIndent: Int)?
        var isFirstLine = true

        init(source: String, path: String) {
            self.path = path
            self.chars = Array(source.utf16)
            var result: [LogicalLine] = []
            var current: [PythonToken] = []
            var indent = 0
            for token in PythonLexer.tokenize(source) {
                switch token.kind {
                case .newline:
                    if !current.isEmpty { result.append(LogicalLine(tokens: current, indent: indent)) }
                    current = []
                case .comment:
                    continue
                default:
                    if token.isLineStart { indent = token.indent }
                    current.append(token)
                }
            }
            if !current.isEmpty { result.append(LogicalLine(tokens: current, indent: indent)) }
            self.lines = result
        }

        // MARK: Driver

        mutating func run() {
            for line in lines {
                while scopes.count > 1, scopes[scopes.count - 1].headerIndent >= line.indent {
                    scopes.removeLast()
                }
                handleDocstring(for: line)
                isFirstLine = false
                for statement in splitStatements(line.tokens) {
                    processStatement(statement)
                }
            }
        }

        func snapshot(contentHash: String) -> FileIndexSnapshot {
            var decls = declarations
            // An instance attribute is dropped when the class body already declares the same name.
            let classLevel = Set(decls.map { "\($0.enclosing ?? ""):\($0.name)" })
            for entry in instanceAttributes where !classLevel.contains("\(entry.qualified):\(entry.declaration.name)") {
                decls.append(entry.declaration)
            }
            let declared = decls.sorted { $0.range.offset < $1.range.offset }.map { pending in
                SymbolDeclaration(
                    name: pending.name,
                    qualifiedName: pending.qualifiedName,
                    kind: pending.kind,
                    language: .python,
                    filePath: path,
                    range: pending.range,
                    enclosingSymbol: pending.enclosing,
                    signature: pending.signature,
                    documentation: pending.documentation,
                    conformances: pending.conformances,
                    modifiers: pending.modifiers
                )
            }
            let facts = PythonFileFacts(
                imports: imports, bindings: bindings, allNames: allNames, moduleDocumentation: moduleDocumentation,
                valueHints: valueHints, callSites: callSites, stringConstants: stringConstants
            )
            return FileIndexSnapshot(
                filePath: path, language: .python, contentHash: contentHash, declarations: declared,
                references: references, imports: topLevelImports, python: facts
            )
        }

        // MARK: Text helpers

        func text(_ from: Int, _ to: Int) -> String {
            guard from < to, from >= 0, to <= chars.count else { return "" }
            return String(decoding: chars[from..<to], as: UTF16.self)
        }

        func range(of token: PythonToken) -> SourceRange {
            SourceRange(offset: token.offset, length: token.length, line: token.line, column: token.column)
        }

        func collapsedText(of tokens: [PythonToken], limit: Int = 200) -> String {
            guard let first = tokens.first, let last = tokens.last else { return "" }
            let raw = text(first.offset, last.offset + last.length)
            let collapsed = raw.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" || $0 == "\r" || $0 == "\\" })
                .joined(separator: " ")
            return collapsed.count > limit ? String(collapsed.prefix(limit)) + "…" : collapsed
        }

        var scope: Scope { scopes[scopes.count - 1] }
        var enclosingName: String? { scope.qualified.isEmpty ? nil : scope.qualified }

        func qualify(_ name: String) -> String {
            scope.qualified.isEmpty ? name : "\(scope.qualified).\(name)"
        }

        // MARK: Token navigation

        func isPunct(_ token: PythonToken, _ value: String) -> Bool {
            token.kind == .punctuation && token.text == value
        }

        func isOpen(_ token: PythonToken) -> Bool {
            token.kind == .punctuation && (token.text == "(" || token.text == "[" || token.text == "{")
        }

        func isClose(_ token: PythonToken) -> Bool {
            token.kind == .punctuation && (token.text == ")" || token.text == "]" || token.text == "}")
        }

        /// Index of the bracket that closes the one at `open`, or the last index when unbalanced.
        func matchingClose(_ tokens: [PythonToken], from open: Int) -> Int {
            var depth = 0
            for i in open..<tokens.count {
                if isOpen(tokens[i]) { depth += 1 }
                else if isClose(tokens[i]) {
                    depth -= 1
                    if depth == 0 { return i }
                }
            }
            return tokens.count - 1
        }

        /// Splits at depth-0 commas inside `tokens[from..<to]`.
        func splitCommas(_ tokens: [PythonToken], from: Int, to: Int) -> [[PythonToken]] {
            var parts: [[PythonToken]] = []
            var current: [PythonToken] = []
            var depth = 0
            var i = from
            while i < to {
                let token = tokens[i]
                if isOpen(token) { depth += 1 }
                else if isClose(token) { depth = max(0, depth - 1) }
                if depth == 0, isPunct(token, ",") {
                    parts.append(current)
                    current = []
                } else {
                    current.append(token)
                }
                i += 1
            }
            if !current.isEmpty { parts.append(current) }
            return parts
        }

        func splitStatements(_ tokens: [PythonToken]) -> [[PythonToken]] {
            var parts: [[PythonToken]] = []
            var current: [PythonToken] = []
            var depth = 0
            for token in tokens {
                if isOpen(token) { depth += 1 }
                else if isClose(token) { depth = max(0, depth - 1) }
                if depth == 0, isPunct(token, ";") {
                    if !current.isEmpty { parts.append(current) }
                    current = []
                } else {
                    current.append(token)
                }
            }
            if !current.isEmpty { parts.append(current) }
            return parts
        }

        /// Index of the first depth-0 token matching `predicate`, skipping a lambda's parameter colon.
        func firstTopLevel(in tokens: [PythonToken], where predicate: (PythonToken) -> Bool) -> Int? {
            var depth = 0
            var pendingLambdas = 0
            for (i, token) in tokens.enumerated() {
                if isOpen(token) { depth += 1; continue }
                if isClose(token) { depth = max(0, depth - 1); continue }
                guard depth == 0 else { continue }
                if token.kind == .keyword && token.text == "lambda" { pendingLambdas += 1; continue }
                if pendingLambdas > 0 {
                    if isPunct(token, ":") { pendingLambdas -= 1 }
                    continue
                }
                if predicate(token) { return i }
            }
            return nil
        }

        // MARK: Docstrings

        mutating func handleDocstring(for line: LogicalLine) {
            defer { awaitingDocstring = nil }
            guard let docString = documentation(from: line.tokens) else { return }
            if let awaiting = awaitingDocstring, line.indent > awaiting.headerIndent {
                declarations[awaiting.index].documentation = docString
            } else if isFirstLine, scopes.count == 1 {
                moduleDocumentation = docString
            }
        }

        func documentation(from tokens: [PythonToken]) -> String? {
            guard !tokens.isEmpty, tokens.allSatisfy({ $0.kind == .string && !$0.isInterpolated }) else { return nil }
            return tokens.map { cleanedStringBody($0.text) }.joined()
        }

        func cleanedStringBody(_ literal: String) -> String {
            var body = Substring(literal)
            while let first = body.first, first != "'" && first != "\"" { body = body.dropFirst() }
            let quote = body.first ?? "\""
            let triple = body.hasPrefix(String(repeating: quote, count: 3)) && body.count >= 6
            let strip = triple ? 3 : 1
            if body.count >= strip * 2 {
                body = body.dropFirst(strip).dropLast(strip)
            } else {
                body = body.dropFirst(min(strip, body.count))
            }
            return Self.cleandoc(String(body))
        }

        /// Mirrors `inspect.cleandoc`: drops the first line's indent and the common indent of the rest.
        static func cleandoc(_ raw: String) -> String {
            var lines = raw.replacingOccurrences(of: "\r\n", with: "\n")
                .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            guard !lines.isEmpty else { return "" }
            func leadingSpaces(_ s: String) -> Int { s.prefix { $0 == " " || $0 == "\t" }.count }
            let margin = lines.dropFirst().filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map(leadingSpaces).min() ?? 0
            lines[0] = lines[0].trimmingCharacters(in: CharacterSet(charactersIn: " \t"))
            for i in 1..<max(1, lines.count) {
                lines[i] = String(lines[i].dropFirst(min(margin, leadingSpaces(lines[i]))))
            }
            while let last = lines.last, last.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeLast() }
            while let first = lines.first, first.trimmingCharacters(in: .whitespaces).isEmpty { lines.removeFirst() }
            return lines.joined(separator: "\n")
        }

        // MARK: Statements

        mutating func processStatement(_ rawTokens: [PythonToken]) {
            var tokens = rawTokens
            guard let first = tokens.first else { return }

            if isPunct(first, "@") {
                let expression = Array(tokens.dropFirst())
                let name = dottedName(in: expression)
                decorators.append(Decorator(text: "@" + collapsedText(of: expression, limit: 160), name: name))
                let before = callSites.count
                scanExpression(expression, decorator: true)
                // Only the decorator's own call decorates the next definition, not calls nested in its
                // arguments. It is the call whose closing parenthesis ends the expression.
                if let last = expression.indices.last, isPunct(expression[last], ")"),
                   let open = expression.indices.first(where: { isPunct(expression[$0], "(") && matchingClose(expression, from: $0) == last }),
                   open > 0,
                   let site = callSites[before...].indices.first(where: { callSites[$0].calleeRange.offset == expression[open - 1].offset }) {
                    pendingDecoratorSites.append(site)
                }
                return
            }

            var isAsync = false
            if first.kind == .keyword, first.text == "async", tokens.count > 1 {
                isAsync = true
                tokens.removeFirst()
            }
            let lead = tokens[0]
            let pendingDecorators = decorators
            let decoratorSites = pendingDecoratorSites
            pendingDecoratorSites = []

            switch (lead.kind, lead.text) {
            case (.keyword, "def"):
                decorators = []
                processFunction(tokens, isAsync: isAsync, decorators: pendingDecorators, decoratorSites: decoratorSites)
            case (.keyword, "class"):
                decorators = []
                processClass(tokens, decorators: pendingDecorators, decoratorSites: decoratorSites)
            default:
                decorators = []
                processSimpleOrCompound(tokens)
            }
        }

        mutating func processSimpleOrCompound(_ tokens: [PythonToken]) {
            let lead = tokens[0]
            switch (lead.kind, lead.text) {
            case (.keyword, "import"):
                processImport(tokens)
            case (.keyword, "from"):
                processFromImport(tokens)
            case (.keyword, "global"):
                for name in tokens.dropFirst() where name.kind == .identifier {
                    scopes[scopes.count - 1].globals.insert(name.text)
                }
            case (.keyword, "nonlocal"):
                break
            case (.controlKeyword, "for"):
                processCompound(tokens) { builder, header in builder.processForHeader(header) }
            case (.controlKeyword, "with"):
                processCompound(tokens) { builder, header in builder.processWithHeader(Array(header.dropFirst()), kind: .withTarget) }
            case (.controlKeyword, "except"):
                processCompound(tokens) { builder, header in
                    var rest = Array(header.dropFirst())
                    if let star = rest.first, builder.isPunct(star, "*") { rest.removeFirst() }
                    builder.processWithHeader(rest, kind: .exceptTarget)
                }
            case (.controlKeyword, "case"):
                processCompound(tokens) { builder, header in builder.processCasePattern(Array(header.dropFirst())) }
            case (.controlKeyword, "if"), (.controlKeyword, "elif"), (.controlKeyword, "while"),
                 (.controlKeyword, "match"), (.controlKeyword, "else"), (.controlKeyword, "try"),
                 (.controlKeyword, "finally"):
                processCompound(tokens) { builder, header in builder.scanExpression(Array(header.dropFirst())) }
            case (.keyword, "type"):
                processTypeAlias(tokens)
            default:
                processAssignmentOrExpression(tokens)
            }
        }

        /// Runs `header` on the part before the depth-0 colon and handles an inline body after it.
        mutating func processCompound(
            _ tokens: [PythonToken], header: (inout Builder, [PythonToken]) -> Void
        ) {
            if let colon = firstTopLevel(in: tokens, where: { $0.kind == .punctuation && $0.text == ":" }) {
                header(&self, Array(tokens[..<colon]))
                let body = Array(tokens[(colon + 1)...])
                if !body.isEmpty { processStatement(body) }
            } else {
                header(&self, tokens)
            }
        }

        // MARK: Definitions

        mutating func processFunction(
            _ tokens: [PythonToken], isAsync: Bool, decorators: [Decorator], decoratorSites: [Int] = []
        ) {
            guard tokens.count > 1, tokens[1].kind == .identifier else { return }
            let nameToken = tokens[1]
            let parent = scope
            let isMethod = parent.kind == .class
            let decoratorNames = decorators.map(\.name)

            let isAccessor = decoratorNames.contains { name in
                guard let suffix = name.split(separator: ".").last, name.contains(".") else { return false }
                return Self.isAccessorSuffix(String(suffix))
            }
            let isProperty = decoratorNames.contains { Self.isPropertyDecorator($0) }
            let isStatic = decoratorNames.contains("staticmethod")

            var cursor = 2
            var typeParameterNames: [PythonToken] = []
            if cursor < tokens.count, isPunct(tokens[cursor], "[") {
                let close = matchingClose(tokens, from: cursor)
                typeParameterNames = typeParameterTokens(in: tokens, from: cursor + 1, to: close)
                scanTypeParameterBounds(tokens, from: cursor + 1, to: close)
                cursor = close + 1
            }
            guard cursor < tokens.count, isPunct(tokens[cursor], "(") else { return }
            let closeParen = matchingClose(tokens, from: cursor)

            var kind: SymbolKind = isMethod ? .method : .function
            if isMethod, nameToken.text == "__init__" { kind = .initializer }
            if isMethod, isProperty { kind = .property }

            let colonIndex = firstTopLevel(in: Array(tokens[closeParen...]), where: { $0.kind == .punctuation && $0.text == ":" })
                .map { $0 + closeParen } ?? tokens.count
            let signatureTokens = Array(tokens[0..<min(colonIndex, tokens.count)])
            var modifiers = decorators.map(\.text)
            if isAsync { modifiers.insert("async", at: 0) }
            let qualified = qualify(nameToken.text)

            // A property's setter and deleter share the getter's name: the getter is the declaration.
            var declarationIndex: Int?
            if !(isMethod && isAccessor) {
                declarations.append(PendingDeclaration(
                    name: nameToken.text, qualifiedName: qualified, kind: kind, range: range(of: nameToken),
                    enclosing: enclosingName,
                    signature: (isAsync ? "async " : "") + collapsedText(of: signatureTokens),
                    documentation: nil, conformances: [], modifiers: modifiers
                ))
                declarationIndex = declarations.count - 1
                for site in decoratorSites { callSites[site].decorates = qualified }
            }

            // Parameters' defaults and annotations are evaluated where the function is defined.
            var receiver: String?
            var parameters: [(token: PythonToken, isFirst: Bool)] = []
            for (position, part) in splitCommas(tokens, from: cursor + 1, to: closeParen).enumerated() {
                var items = part
                while let head = items.first, isPunct(head, "*") || isPunct(head, "**") || isPunct(head, "/") {
                    items.removeFirst()
                }
                guard let nameTok = items.first, nameTok.kind == .identifier || nameTok.kind == .keyword,
                      nameTok.kind == .identifier || nameTok.text == "self" || nameTok.text == "cls" else { continue }
                parameters.append((nameTok, position == 0))
                if position == 0, isMethod, !isStatic { receiver = nameTok.text }
                var index = 1
                if index < items.count, isPunct(items[index], ":") {
                    var end = index + 1
                    while end < items.count, !(isPunct(items[end], "=") && depthIsZero(items, upTo: end)) { end += 1 }
                    let annotation = Array(items[(index + 1)..<end])
                    scanExpression(annotation, override: .typeReference)
                    if let hint = annotationHint(annotation) {
                        valueHints.append(PythonValueHint(
                            scope: qualified, name: nameTok.text, typeName: hint, range: range(of: nameTok)
                        ))
                    }
                    index = end
                }
                if index < items.count, isPunct(items[index], "=") {
                    scanExpression(Array(items[(index + 1)...]))
                }
            }
            if colonIndex > closeParen + 1 {
                let afterParen = Array(tokens[(closeParen + 1)..<colonIndex])
                if let arrow = afterParen.first, isPunct(arrow, "->") {
                    scanExpression(Array(afterParen.dropFirst()), override: .typeReference)
                }
            }

            var newScope = Scope(
                kind: .function, name: nameToken.text, qualified: qualified, headerIndent: lineIndent(of: tokens)
            )
            newScope.declarationIndex = declarationIndex
            newScope.receiver = receiver
            scopes.append(newScope)
            for (token, _) in parameters {
                bindings.append(PythonBinding(
                    name: token.text, kind: .parameter, range: range(of: token), scope: qualified
                ))
            }
            for token in typeParameterNames {
                bindings.append(PythonBinding(
                    name: token.text, kind: .typeParameter, range: range(of: token), scope: qualified
                ))
            }
            if let declarationIndex { awaitingDocstring = (declarationIndex, newScope.headerIndent) }

            if colonIndex + 1 < tokens.count {
                let body = Array(tokens[(colonIndex + 1)...])
                handleInlineBody(body, headerIndent: newScope.headerIndent)
            }
        }

        mutating func processClass(_ tokens: [PythonToken], decorators: [Decorator], decoratorSites: [Int] = []) {
            guard tokens.count > 1, tokens[1].kind == .identifier else { return }
            let nameToken = tokens[1]
            let qualified = qualify(nameToken.text)
            var cursor = 2
            var typeParameterNames: [PythonToken] = []
            if cursor < tokens.count, isPunct(tokens[cursor], "[") {
                let close = matchingClose(tokens, from: cursor)
                typeParameterNames = typeParameterTokens(in: tokens, from: cursor + 1, to: close)
                scanTypeParameterBounds(tokens, from: cursor + 1, to: close)
                cursor = close + 1
            }

            var bases: [String] = []
            var colonIndex = tokens.count
            if cursor < tokens.count, isPunct(tokens[cursor], "(") {
                let close = matchingClose(tokens, from: cursor)
                for part in splitCommas(tokens, from: cursor + 1, to: close) {
                    guard let head = part.first else { continue }
                    if head.kind == .identifier, part.count > 2, isPunct(part[1], "=") {
                        scanExpression(Array(part[2...]))
                        continue
                    }
                    let item = isPunct(head, "*") || isPunct(head, "**") ? Array(part.dropFirst()) : part
                    let base = dottedName(in: item)
                    if !base.isEmpty { bases.append(base) }
                    scanExpression(item, override: .typeReference)
                }
                colonIndex = firstTopLevel(in: Array(tokens[close...]), where: { $0.kind == .punctuation && $0.text == ":" })
                    .map { $0 + close } ?? tokens.count
            } else if let colon = firstTopLevel(in: tokens, where: { $0.kind == .punctuation && $0.text == ":" }) {
                colonIndex = colon
            }

            let lastComponents = bases.map { $0.split(separator: ".").last.map(String.init) ?? $0 }
            let isEnum = lastComponents.contains { enumBases.contains($0) }
            var kind: SymbolKind = .class
            if isEnum { kind = .enum }
            else if lastComponents.contains("Protocol") { kind = .protocol }
            else if lastComponents.contains("NamedTuple") || lastComponents.contains("TypedDict")
                || decorators.contains(where: { $0.name.split(separator: ".").last == "dataclass" }) {
                kind = .struct
            }

            declarations.append(PendingDeclaration(
                name: nameToken.text, qualifiedName: qualified, kind: kind, range: range(of: nameToken),
                enclosing: enclosingName,
                signature: collapsedText(of: Array(tokens[0..<min(colonIndex, tokens.count)])),
                documentation: nil, conformances: bases, modifiers: decorators.map(\.text)
            ))
            let index = declarations.count - 1
            for site in decoratorSites { callSites[site].decorates = qualified }
            var newScope = Scope(kind: .class, name: nameToken.text, qualified: qualified, headerIndent: lineIndent(of: tokens))
            newScope.declarationIndex = index
            newScope.isEnum = isEnum
            scopes.append(newScope)
            for token in typeParameterNames {
                bindings.append(PythonBinding(
                    name: token.text, kind: .typeParameter, range: range(of: token), scope: qualified
                ))
            }
            awaitingDocstring = (index, newScope.headerIndent)

            if colonIndex + 1 < tokens.count {
                handleInlineBody(Array(tokens[(colonIndex + 1)...]), headerIndent: newScope.headerIndent)
            }
        }

        /// The first token of a logical line carries its indent. A statement split off a line by `;`
        /// has none, so scopes opened there inherit the enclosing scope's indent plus one.
        func lineIndent(of tokens: [PythonToken]) -> Int {
            if let lead = tokens.first, lead.isLineStart { return lead.indent }
            for token in tokens where token.isLineStart { return token.indent }
            return (scopes.last?.headerIndent ?? -1) + 1
        }

        mutating func handleInlineBody(_ body: [PythonToken], headerIndent: Int) {
            guard !body.isEmpty else { return }
            if let docString = documentation(from: body), let awaiting = awaitingDocstring {
                declarations[awaiting.index].documentation = docString
                awaitingDocstring = nil
                return
            }
            awaitingDocstring = nil
            for statement in splitStatements(body) { processStatement(statement) }
        }

        func depthIsZero(_ tokens: [PythonToken], upTo end: Int) -> Bool {
            var depth = 0
            for i in 0..<end {
                if isOpen(tokens[i]) { depth += 1 }
                else if isClose(tokens[i]) { depth = max(0, depth - 1) }
            }
            return depth == 0
        }

        static func isAccessorSuffix(_ suffix: String) -> Bool { accessorSuffixes.contains(suffix) }
        static func isPropertyDecorator(_ name: String) -> Bool {
            propertyDecorators.contains(name.split(separator: ".").last.map(String.init) ?? name)
        }

        /// Names introduced by a PEP 695 type parameter list `[T, *Ts, **P]`.
        func typeParameterTokens(in tokens: [PythonToken], from: Int, to: Int) -> [PythonToken] {
            splitCommas(tokens, from: from, to: to).compactMap { part in
                part.first { $0.kind == .identifier }
            }
        }

        mutating func scanTypeParameterBounds(_ tokens: [PythonToken], from: Int, to: Int) {
            for part in splitCommas(tokens, from: from, to: to) {
                if let colon = part.firstIndex(where: { isPunct($0, ":") }) {
                    scanExpression(Array(part[(colon + 1)...]), override: .typeReference)
                }
            }
        }

        mutating func processTypeAlias(_ tokens: [PythonToken]) {
            guard tokens.count > 2, tokens[1].kind == .identifier else {
                processAssignmentOrExpression(tokens)
                return
            }
            let nameToken = tokens[1]
            var cursor = 2
            if cursor < tokens.count, isPunct(tokens[cursor], "[") {
                let close = matchingClose(tokens, from: cursor)
                scanTypeParameterBounds(tokens, from: cursor + 1, to: close)
                cursor = close + 1
            }
            if let equals = tokens[cursor...].firstIndex(where: { isPunct($0, "=") }) {
                scanExpression(Array(tokens[(equals + 1)...]), override: .typeReference)
            }
            declareName(nameToken, kind: .typeAlias, signature: collapsedText(of: tokens))
        }

        // MARK: Imports

        mutating func processImport(_ tokens: [PythonToken]) {
            for part in splitCommas(tokens, from: 1, to: tokens.count) {
                var names: [PythonToken] = []
                var alias: PythonToken?
                var index = 0
                while index < part.count {
                    let token = part[index]
                    if token.kind == .keyword, token.text == "as", index + 1 < part.count {
                        alias = part[index + 1]
                        break
                    }
                    if token.kind == .identifier || token.kind == .keyword { names.append(token) }
                    index += 1
                }
                guard let top = names.first else { continue }
                let module = names.map(\.text).joined(separator: ".")
                for (i, token) in names.enumerated() {
                    references.append(SymbolReference(
                        name: token.text, filePath: path, range: range(of: token), enclosingSymbol: enclosingName,
                        kind: .importModule, qualifier: i == 0 ? nil : names[0..<i].map(\.text).joined(separator: ".")
                    ))
                }
                let bound = alias ?? top
                imports.append(PythonImport(
                    localName: bound.text, module: module, level: 0, member: nil, isStar: false,
                    bindsTopLevelOnly: alias == nil, range: range(of: bound), scope: scope.qualified
                ))
                if !topLevelImports.contains(top.text) { topLevelImports.append(top.text) }
            }
        }

        mutating func processFromImport(_ tokens: [PythonToken]) {
            var level = 0
            var cursor = 1
            while cursor < tokens.count, tokens[cursor].kind == .punctuation,
                  tokens[cursor].text == "." || tokens[cursor].text == "..." {
                level += tokens[cursor].text.count
                cursor += 1
            }
            var moduleParts: [PythonToken] = []
            while cursor < tokens.count, !(tokens[cursor].kind == .keyword && tokens[cursor].text == "import") {
                if tokens[cursor].kind == .identifier || tokens[cursor].kind == .keyword { moduleParts.append(tokens[cursor]) }
                cursor += 1
            }
            guard cursor < tokens.count else { return }
            let module = moduleParts.map(\.text).joined(separator: ".")
            let moduleText = String(repeating: ".", count: level) + module
            for (i, token) in moduleParts.enumerated() {
                references.append(SymbolReference(
                    name: token.text, filePath: path, range: range(of: token), enclosingSymbol: enclosingName,
                    kind: .importModule,
                    qualifier: i == 0 ? (level > 0 ? String(repeating: ".", count: level) : nil)
                        : String(repeating: ".", count: level) + moduleParts[0..<i].map(\.text).joined(separator: ".")
                ))
            }
            if level == 0, let top = moduleParts.first, !topLevelImports.contains(top.text) {
                topLevelImports.append(top.text)
            }

            var members = Array(tokens[(cursor + 1)...])
            if let open = members.first, isPunct(open, "(") {
                members.removeFirst()
                if let last = members.last, isPunct(last, ")") { members.removeLast() }
            }
            for part in splitCommas(members, from: 0, to: members.count) {
                guard let head = part.first else { continue }
                if isPunct(head, "*") {
                    imports.append(PythonImport(
                        localName: nil, module: module, level: level, member: nil, isStar: true,
                        range: range(of: head), scope: scope.qualified
                    ))
                    continue
                }
                guard head.kind == .identifier || head.kind == .keyword else { continue }
                var alias: PythonToken?
                if part.count >= 3, part[1].kind == .keyword, part[1].text == "as" { alias = part[2] }
                references.append(SymbolReference(
                    name: head.text, filePath: path, range: range(of: head), enclosingSymbol: enclosingName,
                    kind: .importModule, qualifier: moduleText.isEmpty ? nil : moduleText
                ))
                let bound = alias ?? head
                imports.append(PythonImport(
                    localName: bound.text, module: module, level: level, member: head.text,
                    range: range(of: bound), scope: scope.qualified, memberRange: range(of: head)
                ))
            }
        }

        // MARK: Binding statements

        mutating func processForHeader(_ header: [PythonToken]) {
            var body = Array(header.dropFirst())
            if let first = body.first, first.kind == .keyword, first.text == "async" { body.removeFirst() }
            guard let inIndex = firstTopLevel(in: body, where: { $0.kind == .keyword && $0.text == "in" }) else {
                scanExpression(body)
                return
            }
            bindTarget(Array(body[..<inIndex]), kind: .loopTarget)
            scanExpression(Array(body[(inIndex + 1)...]))
        }

        /// `with a as b, c as (d, e)` and `except E as e`: targets after `as` are bound, the rest is read.
        mutating func processWithHeader(_ tokens: [PythonToken], kind: PythonBinding.Kind) {
            var expression: [PythonToken] = []
            var index = 0
            var depth = 0
            while index < tokens.count {
                let token = tokens[index]
                if isOpen(token) { depth += 1 }
                else if isClose(token) { depth = max(0, depth - 1) }
                if token.kind == .keyword, token.text == "as", depth <= 1 {
                    var end = index + 1
                    var targetDepth = 0
                    while end < tokens.count {
                        let t = tokens[end]
                        if isOpen(t) { targetDepth += 1 }
                        else if isClose(t) {
                            if targetDepth == 0 { break }
                            targetDepth -= 1
                        } else if targetDepth == 0, isPunct(t, ",") { break }
                        end += 1
                    }
                    bindTarget(Array(tokens[(index + 1)..<end]), kind: kind)
                    index = end
                    continue
                }
                expression.append(token)
                index += 1
            }
            scanExpression(expression)
        }

        mutating func processCasePattern(_ tokens: [PythonToken]) {
            var pattern = tokens
            if let guardIndex = firstTopLevel(in: tokens, where: { $0.kind == .controlKeyword && $0.text == "if" }) {
                pattern = Array(tokens[..<guardIndex])
                scanExpression(Array(tokens[(guardIndex + 1)...]))
            }
            var i = 0
            var argumentDepth: [Int] = []
            var depth = 0
            while i < pattern.count {
                let token = pattern[i]
                if isOpen(token) {
                    depth += 1
                    argumentDepth.append(i > 0 && pattern[i - 1].kind == .identifier ? depth : 0)
                } else if isClose(token) {
                    depth = max(0, depth - 1)
                    if !argumentDepth.isEmpty { argumentDepth.removeLast() }
                }
                if token.kind == .identifier {
                    let previous = i > 0 ? pattern[i - 1] : nil
                    let next = i + 1 < pattern.count ? pattern[i + 1] : nil
                    let afterDot = previous.map { isPunct($0, ".") } ?? false
                    let beforeDotOrCall = next.map { isPunct($0, ".") || isPunct($0, "(") } ?? false
                    let isKeywordPattern = next.map { isPunct($0, "=") } ?? false
                    if afterDot || beforeDotOrCall {
                        references.append(reference(for: pattern, at: i, override: nil))
                    } else if isKeywordPattern || token.text == "_" {
                        // `Point(x=a)`: `x` names an attribute, `_` is a wildcard.
                    } else {
                        bindName(token, kind: .capture, annotation: nil)
                    }
                }
                i += 1
            }
        }

        // MARK: Assignments and expressions

        mutating func processAssignmentOrExpression(_ tokens: [PythonToken]) {
            var equalsIndexes: [Int] = []
            var colonIndex: Int?
            var augmented = false
            var depth = 0
            var lambdas = 0
            for (i, token) in tokens.enumerated() {
                if isOpen(token) { depth += 1; continue }
                if isClose(token) { depth = max(0, depth - 1); continue }
                guard depth == 0 else { continue }
                if token.kind == .keyword, token.text == "lambda" { lambdas += 1; continue }
                if lambdas > 0 {
                    if isPunct(token, ":") { lambdas -= 1 }
                    continue
                }
                guard token.kind == .punctuation else { continue }
                if token.text == "=" { equalsIndexes.append(i) }
                else if token.text == ":", colonIndex == nil, equalsIndexes.isEmpty { colonIndex = i }
                else if ["+=", "-=", "*=", "/=", "//=", "%=", "**=", ">>=", "<<=", "&=", "|=", "^=", "@="].contains(token.text) {
                    augmented = true
                }
            }

            if augmented {
                scanExpression(tokens)
                return
            }
            if let colon = colonIndex, colon > 0, colon < tokens.count {
                // Annotated assignment: `target: annotation [= value]`.
                let target = Array(tokens[..<colon])
                let annotationEnd = equalsIndexes.first ?? tokens.count
                let annotation = Array(tokens[(colon + 1)..<annotationEnd])
                scanExpression(annotation, override: .typeReference)
                if let equals = equalsIndexes.first, equals + 1 < tokens.count {
                    scanExpression(Array(tokens[(equals + 1)...]))
                    handleAllAssignment(target: target, value: Array(tokens[(equals + 1)...]))
                }
                let valueTokens = equalsIndexes.first.map { Array(tokens[min($0 + 1, tokens.count)...]) } ?? []
                bindTarget(
                    target, kind: .variable, annotation: annotation,
                    hint: annotationHint(annotation) ?? callTarget(valueTokens), constant: stringValue(of: valueTokens)
                )
                return
            }
            guard !equalsIndexes.isEmpty else {
                scanExpression(tokens)
                return
            }
            var boundaries = [-1] + equalsIndexes + [tokens.count]
            let value = Array(tokens[(boundaries[boundaries.count - 2] + 1)...])
            scanExpression(value)
            boundaries.removeLast()
            for t in 0..<(boundaries.count - 1) {
                let target = Array(tokens[(boundaries[t] + 1)..<boundaries[t + 1]])
                handleAllAssignment(target: target, value: value)
                bindTarget(target, kind: .variable, hint: callTarget(value), constant: stringValue(of: value))
            }
        }

        mutating func handleAllAssignment(target: [PythonToken], value: [PythonToken]) {
            guard scope.kind == .module, target.count == 1, target[0].text == "__all__" else { return }
            let names = value.filter { $0.kind == .string && !$0.isInterpolated }.map { cleanedLiteral($0.text) }
            allNames = (allNames ?? []) + names
        }

        func cleanedLiteral(_ literal: String) -> String {
            var body = Substring(literal)
            while let first = body.first, first != "'" && first != "\"" { body = body.dropFirst() }
            guard let quote = body.first else { return "" }
            let strip = body.hasPrefix(String(repeating: quote, count: 3)) && body.count >= 6 ? 3 : 1
            guard body.count >= strip * 2 else { return "" }
            return String(body.dropFirst(strip).dropLast(strip))
        }

        /// Binds the names an assignment-like target introduces, and reads the rest of it.
        mutating func bindTarget(
            _ target: [PythonToken], kind: PythonBinding.Kind, annotation: [PythonToken]? = nil, hint: String? = nil,
            constant: String? = nil
        ) {
            var tokens = target
            while let head = tokens.first, isPunct(head, "*") { tokens.removeFirst() }
            guard !tokens.isEmpty else { return }

            if let first = tokens.first, isOpen(first), matchingClose(tokens, from: 0) == tokens.count - 1,
               !isPunct(first, "{") {
                for part in splitCommas(tokens, from: 1, to: tokens.count - 1) { bindTarget(part, kind: kind) }
                return
            }
            let parts = splitCommas(tokens, from: 0, to: tokens.count)
            if parts.count > 1 {
                for part in parts { bindTarget(part, kind: kind) }
                return
            }

            if tokens.count == 1, tokens[0].kind == .identifier {
                bindName(tokens[0], kind: kind, annotation: annotation)
                if let constant, scope.kind != .function, stringConstants.count < 500 {
                    stringConstants.append(PythonStringConstant(
                        scope: scope.qualified, name: tokens[0].text, value: constant, range: range(of: tokens[0])
                    ))
                }
                if let hint {
                    valueHints.append(PythonValueHint(
                        scope: scope.qualified, name: tokens[0].text, typeName: hint, range: range(of: tokens[0])
                    ))
                }
                return
            }
            // `self.attribute = value` declares an instance attribute on the enclosing class.
            if tokens.count == 3, tokens[0].text == scope.receiver, scope.receiver != nil,
               isPunct(tokens[1], "."), tokens[2].kind == .identifier,
               let classScope = enclosingClassScope() {
                declareInstanceAttribute(tokens[2], in: classScope, annotation: annotation)
                if let hint {
                    valueHints.append(PythonValueHint(
                        scope: classScope.qualified, name: tokens[2].text, typeName: hint, range: range(of: tokens[2])
                    ))
                }
            }
            scanExpression(tokens)
        }

        func enclosingClassScope() -> Scope? {
            guard scopes.count >= 2 else { return nil }
            let parent = scopes[scopes.count - 2]
            return parent.kind == .class && scope.kind == .function ? parent : nil
        }

        mutating func declareInstanceAttribute(_ token: PythonToken, in classScope: Scope, annotation: [PythonToken]?) {
            let key = "\(classScope.qualified).\(token.text)"
            guard !instanceAttributes.contains(where: { "\($0.qualified).\($0.declaration.name)" == key }) else { return }
            instanceAttributes.append((classScope.qualified, PendingDeclaration(
                name: token.text, qualifiedName: key, kind: .property, range: range(of: token),
                enclosing: classScope.qualified, signature: nil, documentation: nil, conformances: [],
                modifiers: ["instance"]
            )))
        }

        mutating func bindName(_ token: PythonToken, kind: PythonBinding.Kind, annotation: [PythonToken]?) {
            if scope.kind == .function {
                guard !scope.globals.contains(token.text) else { return }
                bindings.append(PythonBinding(
                    name: token.text, kind: kind, range: range(of: token), scope: scope.qualified
                ))
                return
            }
            var symbolKind: SymbolKind = scope.kind == .class ? (scope.isEnum ? .enumCase : .property) : .variable
            if let annotation, annotation.contains(where: { $0.text == "TypeAlias" }) { symbolKind = .typeAlias }
            if kind == .variable {
                declareName(token, kind: symbolKind, signature: nil)
            } else {
                bindings.append(PythonBinding(
                    name: token.text, kind: kind, range: range(of: token), scope: scope.qualified
                ))
            }
        }

        /// Declares the first binding of a name in the current module or class scope. Later rebindings
        /// of the same name are references to it, not new declarations.
        mutating func declareName(_ token: PythonToken, kind: SymbolKind, signature: String?) {
            let key = "\(scope.qualified):\(token.text)"
            guard declaredNames.insert(key).inserted else { return }
            declarations.append(PendingDeclaration(
                name: token.text, qualifiedName: qualify(token.text), kind: kind, range: range(of: token),
                enclosing: enclosingName, signature: signature, documentation: nil, conformances: [], modifiers: []
            ))
        }

        // MARK: Expression references

        mutating func scanExpression(_ tokens: [PythonToken], override: ReferenceKind? = nil, decorator: Bool = false) {
            guard !tokens.isEmpty else { return }
            var skip = Set<Int>()
            var matches = [Int?](repeating: nil, count: tokens.count)
            var stack: [Int] = []
            for (i, token) in tokens.enumerated() {
                if isOpen(token) { stack.append(i) }
                else if isClose(token), let open = stack.popLast() { matches[open] = i }
            }

            // Comprehension variables are visible inside their bracket group only.
            for (open, closeOpt) in matches.enumerated() {
                guard let close = closeOpt else { continue }
                var depth = 0
                var i = open + 1
                while i < close {
                    let token = tokens[i]
                    if isOpen(token) { depth += 1 }
                    else if isClose(token) { depth = max(0, depth - 1) }
                    else if depth == 0, token.kind == .controlKeyword, token.text == "for" {
                        var end = i + 1
                        var inner = 0
                        while end < close {
                            let t = tokens[end]
                            if isOpen(t) { inner += 1 }
                            else if isClose(t) { inner = max(0, inner - 1) }
                            else if inner == 0, t.kind == .keyword, t.text == "in" { break }
                            end += 1
                        }
                        for target in i + 1..<end where tokens[target].kind == .identifier {
                            let previous = tokens[target - 1]
                            let next = target + 1 < tokens.count ? tokens[target + 1] : nil
                            if isPunct(previous, ".") { continue }
                            if let next, isPunct(next, ".") || isPunct(next, "(") || isPunct(next, "[") { continue }
                            skip.insert(target)
                            bindings.append(PythonBinding(
                                name: tokens[target].text, kind: .comprehension, range: range(of: tokens[target]),
                                scope: scope.qualified, validFrom: tokens[open].offset,
                                validTo: tokens[close].offset + 1
                            ))
                        }
                    }
                    i += 1
                }
            }

            // Lambda parameters are visible in the lambda's body only.
            for (index, token) in tokens.enumerated() where token.kind == .keyword && token.text == "lambda" {
                var colon = index + 1
                var depth = 0
                while colon < tokens.count {
                    let t = tokens[colon]
                    if isOpen(t) { depth += 1 }
                    else if isClose(t) { depth = max(0, depth - 1) }
                    else if depth == 0, isPunct(t, ":") { break }
                    colon += 1
                }
                var bodyEnd = tokens.count
                var bodyDepth = 0
                var scan = min(colon + 1, tokens.count)
                while scan < tokens.count {
                    let t = tokens[scan]
                    if isOpen(t) { bodyDepth += 1 }
                    else if isClose(t) {
                        if bodyDepth == 0 { bodyEnd = scan; break }
                        bodyDepth -= 1
                    } else if bodyDepth == 0, isPunct(t, ",") { bodyEnd = scan; break }
                    scan += 1
                }
                let validTo = bodyEnd < tokens.count ? tokens[bodyEnd].offset : (tokens.last.map { $0.offset + $0.length } ?? 0)
                for part in splitCommas(tokens, from: index + 1, to: min(colon, tokens.count)) {
                    var items = part
                    while let head = items.first, isPunct(head, "*") || isPunct(head, "**") { items.removeFirst() }
                    guard let nameToken = items.first, nameToken.kind == .identifier else { continue }
                    skip.insert(tokens.firstIndex(of: nameToken) ?? -1)
                    bindings.append(PythonBinding(
                        name: nameToken.text, kind: .lambdaParameter, range: range(of: nameToken),
                        scope: scope.qualified, validFrom: token.offset, validTo: validTo
                    ))
                }
            }

            // Walrus targets and keyword-argument names are binding sites, not reads.
            var openStack: [Int] = []
            for (i, token) in tokens.enumerated() {
                if isOpen(token) { openStack.append(i) }
                else if isClose(token) { _ = openStack.popLast() }
                guard token.kind == .identifier else { continue }
                let next = i + 1 < tokens.count ? tokens[i + 1] : nil
                if let next, isPunct(next, ":=") {
                    skip.insert(i)
                    bindName(token, kind: .walrus, annotation: nil)
                    continue
                }
                if let next, isPunct(next, "="), let open = openStack.last, tokens[open].text == "(",
                   i > 0, isPunct(tokens[i - 1], "(") || isPunct(tokens[i - 1], ",") {
                    skip.insert(i)
                }
            }

            for (i, token) in tokens.enumerated() {
                guard !skip.contains(i), token.kind == .identifier else { continue }
                references.append(reference(for: tokens, at: i, override: override))
            }
            recordCallSites(tokens, closes: matches)
        }

        /// Records each call that passes a plain string, with the string and name arguments it passes.
        mutating func recordCallSites(_ tokens: [PythonToken], closes: [Int?]) {
            for (i, token) in tokens.enumerated() where token.kind == .identifier {
                guard i + 1 < tokens.count, isPunct(tokens[i + 1], "("), let close = closes[i + 1] else { continue }
                var arguments: [PythonCallArgument] = []
                for (position, part) in splitCommas(tokens, from: i + 2, to: close).enumerated() {
                    if let argument = callArgument(part, at: position) { arguments.append(argument) }
                }
                guard arguments.contains(where: { $0.kind != .name }) else { continue }
                let ref = reference(for: tokens, at: i, override: nil)
                let callee = ref.qualifier.flatMap { $0 == PythonIndexer.unknownReceiver ? nil : $0 }
                    .map { "\($0).\(token.text)" } ?? token.text
                callSites.append(PythonCallSite(
                    callee: callee, calleeRange: range(of: token), scope: scope.qualified, arguments: arguments
                ))
            }
        }

        func callArgument(_ part: [PythonToken], at position: Int) -> PythonCallArgument? {
            var tokens = part
            var label: String?
            if tokens.count > 2, tokens[0].kind == .identifier, isPunct(tokens[1], "=") {
                label = tokens[0].text
                tokens.removeFirst(2)
            }
            guard let first = tokens.first, let last = tokens.last else { return nil }

            if tokens.allSatisfy({ $0.kind == .string && !$0.isInterpolated }) {
                let value = tokens.map { cleanedLiteral($0.text) }.joined()
                let whole = SourceRange(offset: first.offset, length: last.offset + last.length - first.offset, line: first.line, column: first.column)
                return PythonCallArgument(index: position, label: label, kind: .string, value: value, range: whole)
            }
            if (isPunct(first, "[") && isPunct(last, "]") || isPunct(first, "(") && isPunct(last, ")")),
               matchingClose(tokens, from: 0) == tokens.count - 1 {
                let items = splitCommas(tokens, from: 1, to: tokens.count - 1)
                guard !items.isEmpty, items.allSatisfy({ $0.count == 1 && $0[0].kind == .string && !$0[0].isInterpolated }) else { return nil }
                let whole = SourceRange(offset: first.offset, length: last.offset + last.length - first.offset, line: first.line, column: first.column)
                return PythonCallArgument(
                    index: position, label: label, kind: .stringList,
                    value: items.map { cleanedLiteral($0[0].text) }.joined(separator: ","), range: whole
                )
            }

            // A dotted name, possibly called: `views.orders` or `OrderView.as_view()`.
            var names: [PythonToken] = []
            var cursor = 0
            while cursor < tokens.count {
                guard isNameLike(tokens[cursor]) || tokens[cursor].kind == .identifier else { break }
                names.append(tokens[cursor])
                if cursor + 2 < tokens.count, isPunct(tokens[cursor + 1], "."), isNameLike(tokens[cursor + 2]) || tokens[cursor + 2].kind == .identifier {
                    cursor += 2
                } else {
                    cursor += 1
                    break
                }
            }
            guard !names.isEmpty else { return nil }
            if cursor < tokens.count {
                guard isPunct(tokens[cursor], "("), matchingClose(tokens, from: cursor) == tokens.count - 1 else { return nil }
            }
            return PythonCallArgument(
                index: position, label: label, kind: .name, value: names.map(\.text).joined(separator: "."),
                range: range(of: names[names.count - 1]), segments: names.map { range(of: $0) }
            )
        }

        func reference(for tokens: [PythonToken], at i: Int, override: ReferenceKind?) -> SymbolReference {
            let token = tokens[i]
            let next = i + 1 < tokens.count ? tokens[i + 1] : nil
            let isCall = next.map { isPunct($0, "(") } ?? false
            var qualifier: String?
            var isMember = false

            if i > 0, isPunct(tokens[i - 1], ".") {
                isMember = true
                var names: [String] = []
                var dot = i - 1
                var plainChain = true
                while true {
                    let k = dot - 1
                    guard k >= 0, isNameLike(tokens[k]) else {
                        plainChain = false
                        break
                    }
                    names.insert(tokens[k].text, at: 0)
                    if k - 1 >= 0, isPunct(tokens[k - 1], ".") { dot = k - 1 } else { break }
                }
                // A receiver that is a call, subscript or literal has no name the resolver can follow.
                qualifier = plainChain ? names.joined(separator: ".") : PythonIndexer.unknownReceiver
            }

            let kind: ReferenceKind
            if isCall { kind = .call }
            else if let override { kind = override }
            else if isMember { kind = .memberAccess }
            else { kind = .identifier }
            return SymbolReference(
                name: token.text, filePath: path, range: range(of: token), enclosingSymbol: enclosingName,
                kind: kind, qualifier: qualifier
            )
        }

        /// The text of a value that is nothing but plain string literals.
        func stringValue(of tokens: [PythonToken]) -> String? {
            guard !tokens.isEmpty, tokens.allSatisfy({ $0.kind == .string && !$0.isInterpolated }) else { return nil }
            return tokens.map { cleanedLiteral($0.text) }.joined()
        }

        /// `Name(...)` or `a.b.Name(...)` and nothing else: the dotted callee, which may be a class.
        func callTarget(_ tokens: [PythonToken]) -> String? {
            let name = dottedName(in: tokens)
            guard !name.isEmpty else { return nil }
            let consumed = name.split(separator: ".").count * 2 - 1
            guard consumed < tokens.count, isPunct(tokens[consumed], "("),
                  matchingClose(tokens, from: consumed) == tokens.count - 1 else { return nil }
            return name
        }

        /// A dotted class name from an annotation: `Foo`, `"Foo"`, `Foo | None` or `Optional[Foo]`.
        func annotationHint(_ tokens: [PythonToken]) -> String? {
            guard !tokens.isEmpty else { return nil }
            if tokens.count == 1, tokens[0].kind == .string, !tokens[0].isInterpolated {
                let literal = cleanedLiteral(tokens[0].text)
                return literal.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." } && !literal.isEmpty ? literal : nil
            }
            if tokens.contains(where: { isPunct($0, "|") }) {
                let operands = tokens.split(whereSeparator: { isPunct($0, "|") }).map(Array.init)
                    .filter { !($0.count == 1 && $0[0].text == "None") }
                return operands.count == 1 ? annotationHint(operands[0]) : nil
            }
            if tokens.count >= 4, tokens[0].text == "Optional", isPunct(tokens[1], "["),
               matchingClose(tokens, from: 1) == tokens.count - 1 {
                return annotationHint(Array(tokens[2..<(tokens.count - 1)]))
            }
            let name = dottedName(in: tokens)
            guard !name.isEmpty, name.split(separator: ".").count * 2 - 1 == tokens.count else { return nil }
            return name
        }

        func isNameLike(_ token: PythonToken) -> Bool {
            token.kind == .identifier || (token.kind == .keyword && (token.text == "self" || token.text == "cls"))
        }

        func dottedName(in tokens: [PythonToken]) -> String {
            var parts: [String] = []
            var index = 0
            while index < tokens.count {
                let token = tokens[index]
                guard token.kind == .identifier || token.kind == .keyword else { break }
                parts.append(token.text)
                if index + 1 < tokens.count, isPunct(tokens[index + 1], "."), index + 2 < tokens.count {
                    index += 2
                } else {
                    break
                }
            }
            return parts.joined(separator: ".")
        }
    }
}
