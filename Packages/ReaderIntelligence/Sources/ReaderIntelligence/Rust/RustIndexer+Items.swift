import Foundation

// Modules, types, functions and the other things an item can be.
extension RustIndexer {
    /// How many names of an item macro are kept. Longer ones hold code, whose items are declared by themselves.
    private static let maxMacroArguments = 64

    mutating func readItems(_ range: Range<Int>) {
        guard !stack.isLow else { return }
        var index = range.lowerBound
        while index < range.upperBound {
            let (prefix, start) = readPrefix(at: index, limit: range.upperBound)
            guard start < range.upperBound else { return }
            if let end = readItem(prefix, at: start, limit: range.upperBound) {
                index = max(end, start + 1)
            } else if list.isAt(start, "{") {
                // A macro such as `cfg_if!` puts items inside braces of its own.
                let close = list.close(of: start, limit: range.upperBound)
                readItems(start + 1..<max(close, start + 1))
                index = close + 1
            } else {
                index = max(readOperand(at: start, limit: range.upperBound).end, start + 1)
            }
        }
    }

    /// Reads the item at `index` and returns where it ends, or `nil` when no item starts there.
    mutating func readItem(_ prefix: Prefix, at index: Int, limit: Int) -> Int? {
        guard list.kind(index) != .string else { return nil }
        switch list.text(index) {
        case "fn": return readFunction(prefix, at: index, limit: limit)
        case "struct": return readStruct(prefix, at: index, limit: limit)
        case "enum": return readEnum(prefix, at: index, limit: limit)
        case "trait": return readTrait(prefix, at: index, limit: limit)
        case "impl": return readImplementation(prefix, at: index, limit: limit)
        case "mod": return readModule(prefix, at: index, limit: limit)
        case "use": return readUse(prefix, at: index, limit: limit)
        case "type": return readTypeAlias(prefix, at: index, limit: limit)
        case "static": return readConstant(prefix, at: index, limit: limit)
        case "const" where !list.isAt(index + 1, "{"): return readConstant(prefix, at: index, limit: limit)
        case "extern": return readExtern(prefix, at: index, limit: limit)
        case "union" where list.isIdentifier(index + 1) && ["{", "<", "where"].contains(list.text(index + 2)):
            return readStruct(prefix, at: index, limit: limit)
        case "macro_rules" where list.isAt(index + 1, "!") && list.isIdentifier(index + 2):
            declare(index + 2, as: .macro, prefix, signature: index..<index + 3)
            readBodyWithoutParameters(ofMacro: index + 2, limit: limit)
            return list.close(of: index + 3, limit: limit) + 1
        case "macro" where list.isIdentifier(index + 1):
            declare(index + 1, as: .macro, prefix, signature: index..<index + 2)
            let body = list.firstIndex(in: index + 2..<limit) { list.isAt($0, "{") } ?? limit
            return list.close(of: body, limit: limit) + 1
        default: return readItemMacro(at: index, limit: limit)
        }
    }

    /// The body of `macro_rules! name { () => { items } }` is plain source. Any other macro makes its items from what
    /// it is given, so they are not known here.
    private mutating func readBodyWithoutParameters(ofMacro name: Int, limit: Int) {
        let open = name + 1
        let close = list.close(of: open, limit: limit)
        guard list.isAt(open + 1, "("), list.isAt(open + 2, ")"), list.isAt(open + 3, "=>"), list.isAt(open + 4, "{") else { return }
        let end = list.close(of: open + 4, limit: close)
        // A second rule would make the choice depend on the call.
        guard end + 1 >= close || (list.isAt(end + 1, ";") && end + 2 >= close) else { return }
        reading(.module, named: qualify("\(list.text(name))!"), to: end) { $0.readItems(open + 5..<max(end, open + 5)) }
    }

    /// `lazy_static! { ... }` and its like, whose braces usually hold items. In a function only a macro with braces
    /// is a statement of its own, since `vec![1].len()` goes on after its brackets.
    private mutating func readItemMacro(at index: Int, limit: Int) -> Int? {
        guard list.isIdentifier(index) || list.isAt(index, "::"),
              let bang = (index..<limit).first(where: { !list.isAt($0, "::") && !list.isIdentifier($0) }),
              list.isAt(bang, "!"), list.isOpenBracket(bang + 1) else { return nil }
        let hasBraces = list.isAt(bang + 1, "{")
        guard hasBraces || scope.kind != .function else { return nil }
        let macro = readPath(at: index, limit: bang + 1, as: .macroUse)
        let close = list.close(of: bang + 1, limit: limit)
        let body = bang + 2..<max(close, bang + 2)
        if scope.kind == .module {
            facts.itemMacros.append(RustFileFacts.ItemMacro(
                name: SymbolTable.baseName(of: macro.text), scope: scope.name, hasArguments: !body.isEmpty,
                arguments: body.filter(list.isIdentifier).prefix(Self.maxMacroArguments).map {
                    RustFileFacts.ItemMacro.Argument(name: list.text($0), range: list[$0].range)
                }
            ))
        }
        if scope.kind == .function {
            readBlock(body)
        } else if hasBraces {
            readItems(body)
        } else {
            readArguments(body)
        }
        return list.isAt(close + 1, ";") ? close + 2 : close + 1
    }

    /// The first `{` or `;` from `start`, where an item's header ends.
    private func bodyStart(from start: Int, limit: Int) -> Int {
        guard start < limit else { return limit }
        return list.firstIndex(in: start..<limit) { list.isAt($0, "{") || list.isAt($0, ";") } ?? limit
    }

    // MARK: - Functions

    /// Where a function's header ends: at its `{` or `;`, or at the `,` that some macros put between functions.
    private func headerEnd(from start: Int, limit: Int) -> Int {
        var index = start
        while index < limit {
            if ["{", ";", ","].contains(where: { list.isAt(index, $0) }) { return index }
            // Bounds are separated by commas too.
            if list.isAt(index, "where") { return bodyStart(from: index, limit: limit) }
            if list.isOpenBracket(index) {
                index = list.close(of: index, limit: limit)
            } else if list.isAt(index, "<"), let close = closeAngle(of: index, limit: limit) {
                index = close
            }
            index += 1
        }
        return limit
    }

    private mutating func readFunction(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let name = keyword + 1
        guard list.isIdentifier(name) else { return name }
        let isMember = scope.kind == .implementation || scope.kind == .trait
        let generics = genericsRange(at: name + 1, limit: limit)
        let open = generics.map { $0.upperBound + 1 } ?? name + 1
        // After an unclosed parenthesis the rest of the file is read on its own.
        guard list.isAt(open, "("), list.isClosed(open) else { return open + 1 }
        let close = list.close(of: open, limit: limit)
        let body = headerEnd(from: close + 1, limit: limit)
        let end = list.isAt(body, "{") ? list.close(of: body, limit: limit) : body

        let declaration = declare(name, as: isMember ? .method : .function, prefix, signature: keyword..<body)
        reading(.function, named: declaration.qualifiedName, to: end) { indexer in
            let visible = indexer.list.offset(name)..<indexer.list.offset(end)
            let clause = indexer.whereClause(in: close + 1..<max(body, close + 1))
            indexer.readGenerics(generics, where: clause, of: declaration, visible: visible)
            for parameter in indexer.splitTypes(open + 1..<max(close, open + 1)) {
                indexer.readParameter(parameter, visible: visible)
            }
            let resultEnd = clause?.lowerBound ?? body
            if indexer.list.isAt(close + 1, "->") {
                indexer.facts.types[declaration.range.offset] = indexer.readType(close + 2..<max(resultEnd, close + 2))
            }
            if body < end, indexer.readsBodies { indexer.readBlock(body + 1..<end) }
        }
        return end + 1
    }

    /// `pattern: Type`, or a form of `self`.
    private mutating func readParameter(_ range: Range<Int>, visible: Range<Int>) {
        var start = range.lowerBound
        while list.isAt(start, "#"), list.isAt(start + 1, "[") { start = list.close(of: start + 1, limit: range.upperBound) + 1 }
        guard start < range.upperBound else { return }
        guard let colon = list.firstIndex(in: start..<range.upperBound, where: { list.isAt($0, ":") }) else {
            // A trait can leave out the name of a parameter only in old editions. `self` has no colon either.
            return
        }
        let type = readType(colon + 1..<range.upperBound)
        readPattern(start..<colon, as: .parameter, visible: visible, type: type)
    }

    // MARK: - Types

    private mutating func readStruct(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let name = keyword + 1
        guard list.isIdentifier(name) else { return name }
        let generics = genericsRange(at: name + 1, limit: limit)
        let afterName = generics.map { $0.upperBound + 1 } ?? name + 1
        let isTuple = list.isAt(afterName, "(")
        let payloadEnd = isTuple ? list.close(of: afterName, limit: limit) : afterName
        let body = bodyStart(from: isTuple ? payloadEnd + 1 : afterName, limit: limit)
        let end = list.isAt(body, "{") ? list.close(of: body, limit: limit) : body

        let declaration = declare(
            name, as: .struct, prefix, signature: keyword..<body, conformances: prefix.derives
        )
        reading(.type, named: declaration.qualifiedName, to: end) { indexer in
            let visible = indexer.list.offset(name)..<indexer.list.offset(end)
            let clause = indexer.whereClause(in: min(payloadEnd, body)..<body)
            indexer.readGenerics(generics, where: clause, of: declaration, visible: visible)
            if isTuple {
                indexer.readPayload(afterName + 1..<max(payloadEnd, afterName + 1), of: declaration)
            } else if body < end {
                indexer.readFields(body + 1..<end)
            }
        }
        return end + 1
    }

    private mutating func readPayload(_ range: Range<Int>, of declaration: SymbolDeclaration) {
        facts.payloads[declaration.range.offset] = splitTypes(range).map { part in
            let (_, start) = readPrefix(at: part.lowerBound, limit: part.upperBound)
            return readType(start..<part.upperBound)
        }
    }

    private mutating func readFields(_ range: Range<Int>) {
        for part in splitTypes(range) {
            let (prefix, name) = readPrefix(at: part.lowerBound, limit: part.upperBound)
            guard name < part.upperBound, list.isIdentifier(name), list.isAt(name + 1, ":") else { continue }
            let declaration = declare(name, as: .property, prefix, signature: name..<part.upperBound)
            facts.types[declaration.range.offset] = readType(name + 2..<part.upperBound)
        }
    }

    private mutating func readEnum(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let name = keyword + 1
        guard list.isIdentifier(name) else { return name }
        let generics = genericsRange(at: name + 1, limit: limit)
        let body = bodyStart(from: generics.map { $0.upperBound + 1 } ?? name + 1, limit: limit)
        let end = list.close(of: body, limit: limit)
        let declaration = declare(name, as: .enum, prefix, signature: keyword..<body, conformances: prefix.derives)
        reading(.type, named: declaration.qualifiedName, to: end) { indexer in
            indexer.readGenerics(
                generics, where: indexer.whereClause(in: name + 1..<body), of: declaration,
                visible: indexer.list.offset(name)..<indexer.list.offset(end)
            )
            for part in indexer.list.splitAtCommas(body + 1..<max(end, body + 1)) { indexer.readVariant(part) }
        }
        return end + 1
    }

    private mutating func readVariant(_ range: Range<Int>) {
        let (prefix, name) = readPrefix(at: range.lowerBound, limit: range.upperBound)
        guard name < range.upperBound, list.isIdentifier(name) else { return }
        let declaration = declare(name, as: .enumCase, prefix, signature: name..<range.upperBound)
        let close = list.close(of: name + 1, limit: range.upperBound)
        if list.isAt(name + 1, "(") {
            readPayload(name + 2..<max(close, name + 2), of: declaration)
        } else if list.isAt(name + 1, "{") {
            reading(.type, named: declaration.qualifiedName, to: close) { $0.readFields(name + 2..<max(close, name + 2)) }
        } else if list.isAt(name + 1, "=") {
            readExpression(name + 2..<range.upperBound)
        }
    }

    private mutating func readTypeAlias(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let name = keyword + 1
        guard list.isIdentifier(name) else { return name }
        let end = list.firstIndex(in: name..<limit) { list.isAt($0, ";") } ?? limit
        let generics = genericsRange(at: name + 1, limit: end)
        let declaration = declare(name, as: .typeAlias, prefix, signature: keyword..<end)
        let visible = list.offset(name)..<list.offset(end)
        readGenerics(generics, where: nil, of: declaration, visible: visible)
        let equals = list.firstIndex(in: name + 1..<end) { list.isAt($0, "=") }
        let afterName = generics.map { $0.upperBound + 1 } ?? name + 1
        if list.isAt(afterName, ":") {
            let bounds = readType(afterName + 1..<(equals ?? end))
            if equals == nil { facts.types[declaration.range.offset] = bounds }
        }
        if let equals { facts.types[declaration.range.offset] = readType(equals + 1..<end) }
        return end + 1
    }

    // MARK: - Traits and implementations

    private mutating func readTrait(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let name = keyword + 1
        guard list.isIdentifier(name) else { return name }
        let generics = genericsRange(at: name + 1, limit: limit)
        let afterName = generics.map { $0.upperBound + 1 } ?? name + 1
        let body = bodyStart(from: afterName, limit: limit)
        let end = list.isAt(body, "{") ? list.close(of: body, limit: limit) : body
        let clause = whereClause(in: afterName..<body)
        let boundsStart = afterName + 1
        // The bounds are read once for their references, and named again here for the hierarchy.
        let bounds = list.isAt(afterName, ":") ? boundsStart..<max(clause?.lowerBound ?? body, boundsStart) : nil
        let declarationIndex = declarations.count
        let declaration = declare(name, as: .protocol, prefix, signature: keyword..<body)
        reading(.trait, named: declaration.qualifiedName, to: end) { indexer in
            let visible = indexer.list.offset(name)..<indexer.list.offset(end)
            indexer.readGenerics(generics, where: clause, of: declaration, visible: visible)
            if let bounds {
                let supertraits = RustTypeText.split(indexer.readType(bounds), at: "+")
                indexer.declarations[declarationIndex] = declaration.conforming(to: supertraits)
            }
            if body < end { indexer.readItems(body + 1..<end) }
        }
        return end + 1
    }

    private mutating func readImplementation(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let generics = genericsRange(at: keyword + 1, limit: limit)
        let header = generics.map { $0.upperBound + 1 } ?? keyword + 1
        let body = bodyStart(from: header, limit: limit)
        let end = list.isAt(body, "{") ? list.close(of: body, limit: limit) : body
        let clause = whereClause(in: min(header, body)..<body)
        let headerEnd = clause?.lowerBound ?? body
        // `for<'a>` starts a bound, and only a plain `for` separates the trait from the type.
        let separator = header < headerEnd
            ? list.firstIndex(in: header..<headerEnd) { list.isAt($0, "for") && !list.isAt($0 + 1, "<") } : nil

        let outer = scope
        let visible = list.offset(keyword)..<list.offset(end)
        let typeParameters = readGenerics(generics, where: clause, of: nil, visible: visible)
        let trait = separator.map { readType((list.isAt(header, "!") ? header + 1 : header)..<$0) }
        let targetRange = (separator.map { $0 + 1 } ?? header)..<max(headerEnd, header)
        let target = readType(targetRange)
        guard let anchor = nameIndex(ofType: targetRange), !target.isEmpty else { return end + 1 }

        let name = SymbolTable.baseName(of: target)
        let declaration = declare(
            anchor, as: .extension, name: name, prefix, signature: keyword..<body, conformances: [trait].compactMap { $0 }
        )
        facts.implementations.append(RustFileFacts.Implementation(
            target: target, trait: trait, scope: outer.name, start: visible.lowerBound, end: visible.upperBound,
            typeParameters: typeParameters, blanket: blanket(targetRange, typeParameters)
        ))
        reading(.implementation, named: declaration.qualifiedName, to: end) { indexer in
            if body < end { indexer.readItems(body + 1..<end) }
        }
        return end + 1
    }

    private func blanket(_ target: Range<Int>, _ typeParameters: [String]) -> RustFileFacts.Implementation.Blanket? {
        guard target.count == 1, typeParameters.contains(list.text(target.lowerBound)) else { return nil }
        let parameter = facts.bindings.last { $0.kind == .typeParameter && $0.name == list.text(target.lowerBound) }
        return parameter?.type == nil ? .everyType : .withinBounds
    }

    // MARK: - Modules and imports

    private mutating func readModule(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let name = keyword + 1
        guard list.isIdentifier(name) else { return name }
        let isInline = list.isAt(name + 1, "{")
        for path in [prefix.modulePath] + prefix.conditionalModulePaths {
            facts.modules.append(RustFileFacts.Module(
                name: list.text(name), scope: scope.name, isInline: isInline, isPublic: prefix.isPublic, path: path
            ))
        }
        let declaration = declare(name, as: .module, prefix, signature: keyword..<name + 1)
        guard isInline else {
            // The name leads to the module's file.
            refer(to: name, as: .importModule, qualifier: "self")
            return name + 2
        }
        let end = list.close(of: name + 1, limit: limit)
        reading(.module, named: declaration.qualifiedName, to: end) { $0.readItems(name + 2..<max(end, name + 2)) }
        return end + 1
    }

    private mutating func readExtern(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int? {
        if list.isAt(keyword + 1, "crate"), list.isIdentifier(keyword + 2) {
            let name = keyword + 2
            let alias = list.isAt(name + 1, "as") && list.isIdentifier(name + 2) ? list.text(name + 2) : list.text(name)
            refer(to: name, as: .importModule, qualifier: "::")
            recordImport(of: list.text(name))
            facts.uses.append(RustFileFacts.Use(
                path: ["", list.text(name)], name: alias, scope: scope.name, isPublic: prefix.isPublic
            ))
            if prefix.modifiers.contains("#[macro_use]") {
                facts.uses.append(RustFileFacts.Use(
                    path: ["", list.text(name)], name: nil, scope: scope.name, isPublic: false, isForMacros: true
                ))
            }
            return (list.firstIndex(in: name..<limit) { list.isAt($0, ";") } ?? limit) + 1
        }
        // `extern "C" { fn declared_elsewhere(); }`
        let open = list.kind(keyword + 1) == .string ? keyword + 2 : keyword + 1
        guard list.isAt(open, "{") else { return nil }
        let close = list.close(of: open, limit: limit)
        readItems(open + 1..<max(close, open + 1))
        return close + 1
    }

    private mutating func readUse(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        let end = list.firstIndex(in: keyword..<limit) { list.isAt($0, ";") } ?? limit
        readUseTree(keyword + 1..<max(end, keyword + 1), after: [], isPublic: prefix.isPublic)
        return end + 1
    }

    /// `a::b::{self, c as d, e::*}`, where `path` is what comes before the tree.
    private mutating func readUseTree(_ range: Range<Int>, after path: [String], isPublic: Bool) {
        guard !stack.isLow else { return }
        var path = path
        var index = range.lowerBound
        func use(as name: String?) {
            facts.uses.append(RustFileFacts.Use(path: path, name: name, scope: scope.name, isPublic: isPublic))
        }
        if list.isAt(index, "::"), path.isEmpty { path = [""] }
        while index < range.upperBound {
            if list.isAt(index, "::") {
                index += 1
            } else if list.isAt(index, "*") {
                return use(as: nil)
            } else if list.isAt(index, "{") {
                let close = list.close(of: index, limit: range.upperBound)
                for part in list.splitAtCommas(index + 1..<max(close, index + 1)) {
                    readUseTree(part, after: path, isPublic: isPublic)
                }
                return
            } else {
                let name = list.text(index)
                // `self` at the end of a path stands for the module before it.
                let isModuleItself = name == "self" && !path.isEmpty
                if list.isIdentifier(index) {
                    refer(to: index, as: .importModule, qualifier: path.isEmpty ? nil : path.joined(separator: "::"))
                    if path.isEmpty || path == [""] { recordImport(of: name) }
                }
                if !isModuleItself { path.append(name) }
                if index + 1 >= range.upperBound { return use(as: path.last ?? name) }
                if list.isAt(index + 1, "as") { return use(as: list.text(index + 2)) }
                index += 1
            }
        }
    }

    // MARK: - Constants

    private mutating func readConstant(_ prefix: Prefix, at keyword: Int, limit: Int) -> Int {
        // `static mut`, and `static ref` inside `lazy_static!`.
        let name = list.isAt(keyword + 1, "mut") || list.isAt(keyword + 1, "ref") ? keyword + 2 : keyword + 1
        let end = list.firstIndex(in: keyword..<limit) { list.isAt($0, ";") } ?? limit
        guard list.isIdentifier(name), name < end else { return end + 1 }
        let equals = list.firstIndex(in: name + 1..<end) { list.isAt($0, "=") } ?? end
        let isNamed = list.text(name) != "_"
        let isMember = scope.kind == .implementation || scope.kind == .trait
        let offset = list[name].range.offset
        if isNamed { declare(name, as: isMember ? .property : .variable, prefix, signature: keyword..<equals) }
        if list.isAt(name + 1, ":") {
            let type = readType(name + 2..<max(equals, name + 2))
            if isNamed { facts.types[offset] = type }
        }
        if equals < end { readExpression(equals + 1..<end) }
        return end + 1
    }
}

private extension SymbolDeclaration {
    func conforming(to types: [String]) -> SymbolDeclaration {
        SymbolDeclaration(
            id: id, name: name, qualifiedName: qualifiedName, kind: kind, language: language, filePath: filePath,
            range: range, enclosingSymbol: enclosingSymbol, signature: signature, documentation: documentation,
            conformances: types, modifiers: modifiers
        )
    }
}
