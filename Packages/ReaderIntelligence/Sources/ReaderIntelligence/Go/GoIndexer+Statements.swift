import Foundation

// Statements, with the names they declare and where those can be used.
extension GoIndexer {
    /// Reads the statements between two braces. Names they declare are visible up to the end of `range`.
    mutating func readBlock(_ range: Range<Int>) {
        readingBlock(to: range.upperBound) { $0.readStatements(range) }
    }

    /// Reads statements in the block that is being read.
    mutating func readStatements(_ range: Range<Int>) {
        guard !stack.isLow else { return }
        var index = range.lowerBound
        while index < range.upperBound { index = max(readStatement(at: index, limit: range.upperBound), index + 1) }
    }

    private mutating func readStatement(at start: Int, limit: Int) -> Int {
        if let end = readDeclaration(at: start, limit: limit) { return end }
        switch list.text(start) {
        case ";":
            return start + 1
        case "{":
            let close = list.close(of: start, limit: limit)
            readBlock(start + 1..<max(close, start + 1))
            return close + 1
        case "if" where list.kind(start) == .controlKeyword:
            return readIf(at: start, limit: limit)
        case "for" where list.kind(start) == .controlKeyword:
            return readFor(at: start, limit: limit)
        case "switch" where list.kind(start) == .controlKeyword, "select" where list.kind(start) == .controlKeyword:
            return readSwitch(at: start, limit: limit)
        case _ where list.isIdentifier(start) && list.isAt(start + 1, ":"):
            return start + 2
        default:
            let end = statementEnd(from: start, limit: limit)
            readSimpleStatement(start..<end)
            return end + 1
        }
    }

    /// The brace that opens the body after a header. A literal there has its type written out, as `[]int{1}`.
    private func bodyOpening(from start: Int, limit: Int) -> Int {
        var index = start
        while let open = list.firstIndex(in: min(index, limit)..<limit, where: { list.isAt($0, "{") }) {
            guard isLiteralOrType(open) else { return open }
            index = list.close(of: open, limit: limit) + 1
        }
        return limit
    }

    private func isLiteralOrType(_ open: Int) -> Bool {
        if list.isAt(open - 1, "struct") || list.isAt(open - 1, "interface") { return true }
        // `struct{}{}` is a value of the type before it.
        if list.isAt(open - 1, "}") { return true }
        var name = open - 1
        if list.isAt(name - 1, "."), list.isIdentifier(name) { name -= 2 }
        return list.isIdentifier(name) && list.isAt(name - 1, "]")
    }

    private mutating func readIf(at keyword: Int, limit: Int) -> Int {
        guard !stack.isLow else { return limit }
        // What the header declares is visible in every branch, so the end of the last one is found first.
        var end = keyword
        repeat {
            let open = bodyOpening(from: end + 1, limit: limit)
            end = list.close(of: open, limit: limit)
            guard list.isAt(end + 1, "else"), end + 1 < limit else { break }
            guard list.isAt(end + 2, "if") else {
                end = list.close(of: end + 2, limit: limit)
                break
            }
            end += 2
        } while end < limit

        readingBlock(to: min(end, limit)) { indexer in
            let open = indexer.bodyOpening(from: keyword + 1, limit: limit)
            indexer.readHeader(keyword + 1..<max(open, keyword + 1))
            let close = indexer.list.close(of: open, limit: limit)
            indexer.readBlock(min(open + 1, close)..<close)
            guard indexer.list.isAt(close + 1, "else"), close + 1 < limit else { return }
            if indexer.list.isAt(close + 2, "if") {
                _ = indexer.readIf(at: close + 2, limit: limit)
            } else if indexer.list.isAt(close + 2, "{") {
                indexer.readBlock(close + 3..<max(indexer.list.close(of: close + 2, limit: limit), close + 3))
            }
        }
        return end + 1
    }

    /// The statements of a header, which `;` separates.
    private mutating func readHeader(_ range: Range<Int>) {
        var index = range.lowerBound
        while index < range.upperBound {
            let end = statementEnd(from: index, limit: range.upperBound)
            readSimpleStatement(index..<end, allowsLiteral: false)
            index = end + 1
        }
    }

    private mutating func readFor(at keyword: Int, limit: Int) -> Int {
        let open = bodyOpening(from: keyword + 1, limit: limit)
        let close = list.close(of: open, limit: limit)
        readingBlock(to: close) { indexer in
            indexer.readHeader(keyword + 1..<max(open, keyword + 1))
            indexer.readBlock(min(open + 1, close)..<close)
        }
        return close + 1
    }

    /// `switch` and `select`, whose clauses are blocks of their own.
    private mutating func readSwitch(at keyword: Int, limit: Int) -> Int {
        let open = bodyOpening(from: keyword + 1, limit: limit)
        let close = list.close(of: open, limit: limit)
        readingBlock(to: close) { indexer in
            let (name, value) = indexer.readSwitchHeader(keyword + 1..<max(open, keyword + 1))
            let isTypeSwitch = indexer.list.isAt(open - 2, "type") && indexer.list.isAt(open - 1, ")")
            var index = open + 1
            while index < close {
                let colon = indexer.list.firstIndex(in: index..<close) { indexer.list.isAt($0, ":") } ?? close
                let next = indexer.nextClause(from: colon + 1, limit: close)
                indexer.readingBlock(to: next) { indexer in
                    let types = indexer.readClause(index + 1..<max(colon, index + 1), isTypeSwitch: isTypeSwitch)
                    if let name {
                        // With no type or several in a clause, the value keeps the type it had.
                        let visible = indexer.visible(from: colon)
                        indexer.bind(name, as: .variable, visible: visible, type: types.single, value: value)
                    }
                    indexer.readStatements(min(colon + 1, next)..<next)
                }
                index = next
            }
        }
        return close + 1
    }

    /// Returns the `v` of `switch v := x.(type)`, which has another type in each clause, and the value of `x`.
    private mutating func readSwitchHeader(_ range: Range<Int>) -> (name: Int?, value: String?) {
        let last = range.last { list.isAt($0, ";") }.map { $0 + 1 } ?? range.lowerBound
        guard range.count > 3, list.isAt(range.upperBound - 2, "type"), list.isAt(last + 1, ":=") else {
            readHeader(range)
            return (nil, nil)
        }
        readHeader(range.lowerBound..<last)
        return (last, readExpression(last + 2..<range.upperBound, allowsLiteral: false))
    }

    private func nextClause(from start: Int, limit: Int) -> Int {
        guard start < limit else { return limit }
        return list.firstIndex(in: start..<limit) { index in
            (list.isAt(index, "case") || list.isAt(index, "default")) && (list.isAt(index - 1, ";") || list.isAt(index - 1, ":"))
        } ?? limit
    }

    /// Reads what follows `case` and returns the types in it. `default` has none.
    private mutating func readClause(_ range: Range<Int>, isTypeSwitch: Bool) -> [String] {
        guard !range.isEmpty else { return [] }
        guard isTypeSwitch else {
            readSimpleStatement(range)
            return []
        }
        return list.splitAtCommas(range).map { parseType(at: $0.lowerBound, limit: $0.upperBound).text }
    }

    /// An assignment, a short declaration, or an expression.
    private mutating func readSimpleStatement(_ range: Range<Int>, allowsLiteral: Bool = true) {
        guard !range.isEmpty else { return }
        let assignment = list.firstIndex(in: range) { list.isAt($0, ":=") || list.isAt($0, "=") }
        guard let assignment else {
            readExpressions(range, allowsLiteral: allowsLiteral)
            return
        }
        let isRange = list.isAt(assignment + 1, "range")
        let start = isRange ? assignment + 2 : assignment + 1
        let values = readExpressions(min(start, range.upperBound)..<range.upperBound, allowsLiteral: allowsLiteral)
        let targets = list.splitAtCommas(range.lowerBound..<assignment)
        guard list.isAt(assignment, ":=") else {
            for target in targets { readExpression(target) }
            return
        }
        for (position, target) in targets.enumerated() where target.count == 1 {
            let value = isRange ? values.first.flatMap { $0.map { "\($0)@\(position)" } }
                : Self.value(at: position, of: values, for: targets.count)
            declareVariable(target.lowerBound, value: value, from: range.upperBound)
        }
    }

    /// `:=` declares only the names that are new in their block. The others keep the declaration they have.
    private mutating func declareVariable(_ name: Int, value: String?, from index: Int) {
        if blockNames.contains(list.text(name)) {
            refer(to: name, as: .identifier)
        } else {
            bind(name, as: .variable, visible: visible(from: index), value: value)
        }
    }
}
