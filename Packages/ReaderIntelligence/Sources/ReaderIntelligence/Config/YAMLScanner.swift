import Foundation

/// Reads YAML line by line, and keeps the keys and plain values with the path that leads to each.
///
/// It follows the parts of YAML that people write in configuration files. Text that is no YAML, such as the braces of a
/// template, is passed over, and reading goes on after it.
struct YAMLScanner {
    struct Entry {
        enum Kind {
            case key
            case scalar
            case anchor
            case alias
        }

        let kind: Kind
        /// The keys around it, and for a key also itself. An item of a list adds `[]`.
        let path: [String]
        let range: Range<Int>
        let text: String
        /// Counted from the top of the file. `---` starts another one.
        let document: Int
    }

    static let item = "[]"
    private static let maxDepth = 60
    private static let words: Set<String> = ["true", "false", "null", "yes", "no", "on", "off", "~"]
    private static let number = TextPattern(#"^[-+]?(?:0x[0-9a-fA-F]+|0o[0-7]+|\.?\d[\d_]*(?:\.\d*)?(?:[eE][-+]?\d+)?)$"#)

    private struct Level {
        let column: Int
        let name: String
        var isItem: Bool { name == YAMLScanner.item }
    }

    let text: ConfigText
    private(set) var entries: [Entry] = []
    private(set) var spans: [HighlightSpan] = []
    private var index = 0
    private var document = 0
    private var levels: [Level] = []

    static func scan(_ text: ConfigText) -> (entries: [Entry], spans: [HighlightSpan]) {
        var scanner = YAMLScanner(text: text)
        while scanner.index < text.count { scanner.readLine() }
        return (scanner.entries, scanner.spans)
    }

    private init(text: ConfigText) { self.text = text }

    // MARK: - Recording

    private mutating func color(_ range: Range<Int>, _ role: SyntaxRole) {
        guard !range.isEmpty else { return }
        spans.append(HighlightSpan(offset: range.lowerBound, length: range.count, role: role))
    }

    private mutating func add(_ kind: Entry.Kind, _ range: Range<Int>, at path: [String], text value: String? = nil) {
        entries.append(Entry(kind: kind, path: path, range: range, text: value ?? text[range], document: document))
    }

    private var path: [String] { levels.prefix(Self.maxDepth).map(\.name) }

    private func isEnd(_ index: Int) -> Bool {
        guard let unit = text[index] else { return true }
        return unit.isBlank || unit == .lineFeed || unit == .carriageReturn
    }

    private func isLineEnd(_ index: Int) -> Bool {
        text[index] == nil || text[index] == .lineFeed || text[index] == .carriageReturn
    }

    // MARK: - Lines

    private mutating func readLine() {
        let start = index
        index = text.skippingBlanks(from: index)
        defer { finishLine() }
        if isLineEnd(index) || text[index] == .hash { return }
        if index == start {
            let isMarker = [UInt16.minus, .dot].contains { mark in (0..<3).allSatisfy { text[index + $0] == mark } } && isEnd(index + 3)
            if isMarker {
                color(index..<index + 3, .directive)
                index = text.skippingBlanks(from: index + 3)
                levels = []
                document += 1
                if isLineEnd(index) || text[index] == .hash { return }
            } else if text[index] == .percent {
                color(index..<text.lineEnd(from: index), .directive)
                index = text.lineEnd(from: index)
                return
            }
        }
        while text[index] == .minus, isEnd(index + 1) {
            let column = index - start
            // A list can start in the column of the key that it belongs to.
            while let last = levels.last, last.column > column || (last.column == column && last.isItem) { levels.removeLast() }
            levels.append(Level(column: column, name: Self.item))
            index = text.skippingBlanks(from: index + 1)
        }
        readProperties()
        guard let key = key(at: index) else {
            readValue(parent: levels.last?.column ?? -1)
            return
        }
        let column = index - start
        while let last = levels.last, last.column >= column { levels.removeLast() }
        levels.append(Level(column: column, name: text[key.name]))
        add(.key, key.name, at: path)
        color(key.whole, .identifier)
        index = text.skippingBlanks(from: key.end)
        readValue(parent: column)
    }

    /// Passes over what is left of the line, which can be a comment.
    private mutating func finishLine() {
        let end = text.lineEnd(from: index)
        let rest = text.skippingBlanks(from: index)
        if rest < end, text[rest] == .hash, rest == 0 || isEnd(rest - 1) { color(rest..<end, .comment) }
        index = end
        while index < text.count {
            index += 1
            if text[index - 1] == .lineFeed { break }
        }
    }

    /// The key at an index, when a colon follows it on the same line.
    private func key(at start: Int) -> (name: Range<Int>, whole: Range<Int>, end: Int)? {
        guard let first = text[start], ![.openBrace, .openBracket, .hash, .pipe, .greaterThan].contains(first) else { return nil }
        if first == .doubleQuote || first == .singleQuote {
            let end = quotedEnd(from: start, limit: text.lineEnd(from: start))
            let colon = text.skippingBlanks(from: end)
            guard text[colon] == .colon, isEnd(colon + 1), end - start >= 2 else { return nil }
            return (start + 1..<end - 1, start..<end, colon + 1)
        }
        var position = start
        while !isLineEnd(position) {
            if text[position] == .colon, isEnd(position + 1) {
                let name = text.trimmed(start..<position)
                return name.isEmpty ? nil : (name, name, position + 1)
            }
            if text[position] == .hash, position > start, isEnd(position - 1) { return nil }
            position += 1
        }
        return nil
    }

    // MARK: - Values

    /// `&name` marks a value and `!tag` states its type.
    private mutating func readProperties() {
        while let unit = text[index], unit == .ampersand || unit == .exclamation {
            let start = index
            while !isEnd(index), ![UInt16.ascii(","), .closeBrace, .closeBracket].contains(text[index]) { index += 1 }
            color(start..<index, unit == .ampersand ? .type : .directive)
            if unit == .ampersand, index > start + 1 { add(.anchor, start..<index, at: path) }
            index = text.skippingBlanks(from: index)
        }
    }

    /// - Parameter parent: The column of the key or list item that the value belongs to.
    private mutating func readValue(parent: Int) {
        readProperties()
        guard let unit = text[index], !isLineEnd(index), unit != .hash else { return }
        switch unit {
        case .pipe, .greaterThan:
            readBlock(parent: parent)
        case .openBrace, .openBracket:
            readFlow()
        case .doubleQuote, .singleQuote:
            readQuoted(at: path)
        case .asterisk:
            readAlias(at: path)
        default:
            let end = plainEnd(from: index)
            readPlain(to: end, at: path)
        }
    }

    /// The lines under `|` or `>`, which belong to the value for as long as they are indented further than its key.
    private mutating func readBlock(parent: Int) {
        let header = index
        while !isEnd(index) { index += 1 }
        color(header..<index, .keyword)
        finishLine()
        let start = index
        var end = index
        while index < text.count {
            let content = text.skippingBlanks(from: index)
            if !isLineEnd(content) {
                guard content - index > parent else { break }
                end = text.lineEnd(from: content)
            }
            let next = text.units[content...].firstIndex(of: .lineFeed).map { $0 + 1 } ?? text.count
            index = next
        }
        color(start..<max(start, end), .string)
        // The caller finishes the line that it started, which is now the last line of the block.
        index = max(start, end)
        if index == start, start > 0 { index = start - 1 }
    }

    private func quotedEnd(from start: Int, limit: Int) -> Int {
        let quote = text[start]
        var position = start + 1
        while position < limit {
            if quote == .doubleQuote, text[position] == .backslash {
                position += 2
            } else if text[position] == quote {
                // Two single quotes stand for one.
                guard quote == .singleQuote, text[position + 1] == quote else { return position + 1 }
                position += 2
            } else {
                position += 1
            }
        }
        return min(position, limit)
    }

    private mutating func readQuoted(at path: [String]) {
        let start = index
        index = quotedEnd(from: start, limit: text.count)
        color(start..<index, .string)
        if index - start > 2 { add(.scalar, start + 1..<index - 1, at: path) }
    }

    private mutating func readAlias(at path: [String]) {
        let start = index
        while !isEnd(index), ![UInt16.ascii(","), .closeBrace, .closeBracket].contains(text[index]) { index += 1 }
        color(start..<index, .type)
        if index > start + 1 { add(.alias, start..<index, at: path) }
    }

    private func plainEnd(from start: Int) -> Int {
        var position = start
        while !isLineEnd(position), !(text[position] == .hash && position > start && isEnd(position - 1)) { position += 1 }
        return position
    }

    private mutating func readPlain(to end: Int, at path: [String]) {
        let range = text.trimmed(index..<end)
        index = end
        guard !range.isEmpty else { return }
        let value = text[range]
        let isWord = range.count <= 5 && Self.words.contains(value.lowercased())
        color(range, isWord ? .keyword : Self.number.matches(value) ? .number : .string)
        add(.scalar, range, at: path, text: value)
    }

    // MARK: - Flow

    /// `{a: 1, b: [x, y]}`, which can go on over several lines.
    private mutating func readFlow() {
        struct Container {
            let isMapping: Bool
            var key: String?
        }
        let outer = path
        var open: [Container] = []
        func inner() -> [String] {
            outer + open.prefix(Self.maxDepth).compactMap { $0.isMapping ? $0.key : Self.item }
        }
        repeat {
            guard let unit = text[index] else { return }
            switch unit {
            case .openBrace, .openBracket:
                open.append(Container(isMapping: unit == .openBrace))
                index += 1
            case .closeBrace, .closeBracket:
                open.removeLast()
                index += 1
            case .ascii(","):
                if open[open.count - 1].isMapping { open[open.count - 1].key = nil }
                index += 1
            case .hash where index > 0 && isEnd(index - 1):
                color(index..<text.lineEnd(from: index), .comment)
                index = text.lineEnd(from: index)
            case .space, .tab, .lineFeed, .carriageReturn, .colon:
                index += 1
            case .ampersand, .exclamation:
                readProperties()
            case .asterisk:
                readAlias(at: inner())
            default:
                let start = index
                let isQuoted = unit == .doubleQuote || unit == .singleQuote
                let end = isQuoted ? quotedEnd(from: start, limit: text.count) : flowPlainEnd(from: start)
                let range = isQuoted ? start..<end : text.trimmed(start..<end)
                let content = isQuoted && range.count >= 2 ? range.lowerBound + 1..<range.upperBound - 1 : range
                let isKey = open[open.count - 1].isMapping && open[open.count - 1].key == nil
                if isKey {
                    open[open.count - 1].key = text[content]
                    add(.key, content, at: inner())
                    color(range, .identifier)
                    index = end
                } else if isQuoted {
                    readQuoted(at: inner())
                } else {
                    readPlain(to: end, at: inner())
                }
                // Text that no rule covers must not stop the reader.
                if index == start { index += 1 }
            }
        } while !open.isEmpty
    }

    private func flowPlainEnd(from start: Int) -> Int {
        var position = start
        while !isLineEnd(position), let unit = text[position] {
            if [UInt16.ascii(","), .openBracket, .closeBracket, .openBrace, .closeBrace].contains(unit) { break }
            if unit == .colon, isEnd(position + 1) || text[position + 1] == .ascii(",") { break }
            if unit == .hash, position > start, isEnd(position - 1) { break }
            position += 1
        }
        return position
    }
}
