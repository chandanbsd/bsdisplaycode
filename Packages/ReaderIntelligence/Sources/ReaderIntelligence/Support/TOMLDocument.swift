import Foundation

/// A TOML value. Numbers and dates keep their source text, since the reader only displays them.
public indirect enum TOMLValue: Hashable, Sendable {
    case string(String)
    case number(String)
    case bool(Bool)
    case datetime(String)
    case array([TOMLValue])
    case table([String: TOMLValue])

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var arrayValue: [TOMLValue]? {
        if case .array(let value) = self { return value }
        return nil
    }

    public var tableValue: [String: TOMLValue]? {
        if case .table(let value) = self { return value }
        return nil
    }

    public subscript(key: String) -> TOMLValue? {
        tableValue?[key]
    }

    /// Walks nested tables: `value[path: "tool", "poetry", "name"]`.
    public subscript(path keys: String...) -> TOMLValue? {
        var current: TOMLValue? = self
        for key in keys { current = current?[key] }
        return current
    }
}

/// A TOML reader for manifests and lock files (`pyproject.toml`, `uv.lock`, `poetry.lock`). It reads
/// data only. A malformed line is skipped and parsing resumes on the next line, so a damaged file still
/// yields everything that could be read.
public enum TOMLDocument {
    public static func parse(_ text: String) -> [String: TOMLValue] {
        var parser = Parser(text)
        return parser.parse()
    }

    private struct Parser {
        let s: [Unicode.Scalar]
        var i = 0
        var root: [String: TOMLValue] = [:]
        var currentTable: [String] = []
        private let stack = StackSpace()

        init(_ text: String) {
            s = Array(text.unicodeScalars)
        }

        var atEnd: Bool { i >= s.count }

        func peek(_ offset: Int = 0) -> Unicode.Scalar? {
            i + offset < s.count ? s[i + offset] : nil
        }

        func matches(_ text: String) -> Bool {
            let scalars = Array(text.unicodeScalars)
            guard i + scalars.count <= s.count else { return false }
            return Array(s[i..<(i + scalars.count)]) == scalars
        }

        mutating func skipLineSpace() {
            while let c = peek(), c == " " || c == "\t" { i += 1 }
        }

        mutating func skipComment() {
            if peek() == "#" { while let c = peek(), c != "\n" { i += 1 } }
        }

        /// Whitespace, newlines and comments.
        mutating func skipTrivia() {
            while let c = peek() {
                if c == " " || c == "\t" || c == "\n" || c == "\r" { i += 1 }
                else if c == "#" { skipComment() }
                else { break }
            }
        }

        mutating func skipToEndOfLine() {
            while let c = peek(), c != "\n" { i += 1 }
        }

        // MARK: Document

        mutating func parse() -> [String: TOMLValue] {
            while true {
                skipTrivia()
                guard !atEnd else { break }
                let before = i
                if peek() == "[" {
                    if !parseHeader() { skipToEndOfLine() }
                } else if !parseKeyValue(into: currentTable) {
                    skipToEndOfLine()
                }
                if i == before { i += 1 }
            }
            return root
        }

        mutating func parseHeader() -> Bool {
            let isArray = matches("[[")
            i += isArray ? 2 : 1
            skipLineSpace()
            guard let path = parseKeyPath(), !path.isEmpty else { return false }
            skipLineSpace()
            guard matches(isArray ? "]]" : "]") else { return false }
            i += isArray ? 2 : 1
            if isArray {
                Self.mutate(&root, path: path.dropLast()) { table in
                    let key = path[path.count - 1]
                    if case .array(var elements)? = table[key] {
                        elements.append(.table([:]))
                        table[key] = .array(elements)
                    } else if table[key] == nil {
                        table[key] = .array([.table([:])])
                    }
                }
            } else {
                Self.mutate(&root, path: path[...]) { _ in }
            }
            currentTable = path
            return true
        }

        mutating func parseKeyValue(into tablePath: [String]) -> Bool {
            guard let keyPath = parseKeyPath(), !keyPath.isEmpty else { return false }
            skipLineSpace()
            guard peek() == "=" else { return false }
            i += 1
            skipLineSpace()
            guard let value = parseValue() else { return false }
            let full = tablePath + keyPath
            Self.mutate(&root, path: full.dropLast()) { table in table[full[full.count - 1]] = value }
            return true
        }

        static func mutate(
            _ dictionary: inout [String: TOMLValue], path: ArraySlice<String>,
            _ body: (inout [String: TOMLValue]) -> Void
        ) {
            guard let key = path.first else {
                body(&dictionary)
                return
            }
            switch dictionary[key] ?? .table([:]) {
            case .table(var table):
                mutate(&table, path: path.dropFirst(), body)
                dictionary[key] = .table(table)
            case .array(var elements):
                if case .table(var table)? = elements.last {
                    mutate(&table, path: path.dropFirst(), body)
                    elements[elements.count - 1] = .table(table)
                    dictionary[key] = .array(elements)
                }
            default:
                break
            }
        }

        // MARK: Keys

        mutating func parseKeyPath() -> [String]? {
            var path: [String] = []
            while true {
                skipLineSpace()
                guard let part = parseKeyPart() else { return path.isEmpty ? nil : path }
                path.append(part)
                skipLineSpace()
                if peek() == "." { i += 1 } else { return path }
            }
        }

        mutating func parseKeyPart() -> String? {
            guard let c = peek() else { return nil }
            if c == "\"" { return parseBasicString(multiline: false) }
            if c == "'" { return parseLiteralString(multiline: false) }
            var key = ""
            while let c = peek(), c.properties.isAlphabetic || (c.value >= 0x30 && c.value <= 0x39) || c == "_" || c == "-" {
                key.unicodeScalars.append(c)
                i += 1
            }
            return key.isEmpty ? nil : key
        }

        // MARK: Values

        mutating func parseValue() -> TOMLValue? {
            guard let c = peek(), !stack.isLow else { return nil }
            switch c {
            case "\"":
                if matches("\"\"\"") { return parseBasicString(multiline: true).map(TOMLValue.string) }
                return parseBasicString(multiline: false).map(TOMLValue.string)
            case "'":
                if matches("'''") { return parseLiteralString(multiline: true).map(TOMLValue.string) }
                return parseLiteralString(multiline: false).map(TOMLValue.string)
            case "[":
                return parseArray()
            case "{":
                return parseInlineTable()
            default:
                return parseBare()
            }
        }

        mutating func parseBare() -> TOMLValue? {
            var token = ""
            while let c = peek(), c != "," && c != "]" && c != "}" && c != "\n" && c != "#" && c != "\r" {
                token.unicodeScalars.append(c)
                i += 1
            }
            token = token.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { return nil }
            if token == "true" { return .bool(true) }
            if token == "false" { return .bool(false) }
            if token.contains(":") || (token.count >= 8 && token.dropFirst(4).first == "-") { return .datetime(token) }
            return .number(token)
        }

        mutating func parseArray() -> TOMLValue? {
            i += 1
            var elements: [TOMLValue] = []
            while true {
                skipTrivia()
                guard let c = peek() else { return .array(elements) }
                if c == "]" {
                    i += 1
                    return .array(elements)
                }
                if c == "," {
                    i += 1
                    continue
                }
                let before = i
                guard let value = parseValue() else {
                    // Unreadable element: skip it so one bad entry does not discard the array.
                    if i == before { i += 1 }
                    continue
                }
                elements.append(value)
            }
        }

        mutating func parseInlineTable() -> TOMLValue? {
            i += 1
            var table: [String: TOMLValue] = [:]
            while true {
                skipLineSpace()
                guard let c = peek() else { return .table(table) }
                if c == "}" {
                    i += 1
                    return .table(table)
                }
                if c == "," {
                    i += 1
                    continue
                }
                if c == "\n" { return .table(table) }
                let before = i
                guard let keyPath = parseKeyPath(), !keyPath.isEmpty else {
                    if i == before { i += 1 }
                    continue
                }
                skipLineSpace()
                guard peek() == "=" else { continue }
                i += 1
                skipLineSpace()
                guard let value = parseValue() else { continue }
                Self.mutate(&table, path: keyPath.dropLast()) { inner in inner[keyPath[keyPath.count - 1]] = value }
            }
        }

        // MARK: Strings

        mutating func parseLiteralString(multiline: Bool) -> String? {
            i += multiline ? 3 : 1
            if multiline, peek() == "\r" { i += 1 }
            if multiline, peek() == "\n" { i += 1 }
            var result = ""
            while let c = peek() {
                if multiline {
                    if matches("'''") {
                        i += 3
                        return result
                    }
                } else {
                    if c == "'" {
                        i += 1
                        return result
                    }
                    if c == "\n" { return nil }
                }
                result.unicodeScalars.append(c)
                i += 1
            }
            return nil
        }

        mutating func parseBasicString(multiline: Bool) -> String? {
            i += multiline ? 3 : 1
            if multiline, peek() == "\r" { i += 1 }
            if multiline, peek() == "\n" { i += 1 }
            var result = ""
            while let c = peek() {
                if c == "\\" {
                    i += 1
                    guard let escaped = peek() else { return nil }
                    i += 1
                    switch escaped {
                    case "b": result.append("\u{08}")
                    case "t": result.append("\t")
                    case "n": result.append("\n")
                    case "f": result.append("\u{0C}")
                    case "r": result.append("\r")
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    case "u": appendUnicode(digits: 4, to: &result)
                    case "U": appendUnicode(digits: 8, to: &result)
                    case " ", "\t", "\n", "\r":
                        // A line-ending backslash trims the newline and the whitespace after it.
                        if multiline {
                            i -= 1
                            while let w = peek(), w == " " || w == "\t" || w == "\n" || w == "\r" { i += 1 }
                        }
                    default: result.unicodeScalars.append(escaped)
                    }
                    continue
                }
                if multiline {
                    if matches("\"\"\"") {
                        i += 3
                        return result
                    }
                } else {
                    if c == "\"" {
                        i += 1
                        return result
                    }
                    if c == "\n" { return nil }
                }
                result.unicodeScalars.append(c)
                i += 1
            }
            return nil
        }

        mutating func appendUnicode(digits: Int, to result: inout String) {
            var value: UInt32 = 0
            var count = 0
            while count < digits, let c = peek(), let digit = UInt32(String(c), radix: 16) {
                value = value * 16 + digit
                i += 1
                count += 1
            }
            if let scalar = Unicode.Scalar(value) { result.unicodeScalars.append(scalar) }
        }
    }
}
