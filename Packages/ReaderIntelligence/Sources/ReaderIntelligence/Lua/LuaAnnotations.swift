import Foundation

/// The `---` lines above a statement, in the form that the Lua language server and EmmyLua read.
struct LuaAnnotations {
    struct Class {
        let name: String
        let range: SourceRange
        let parents: [String]
        var fields: [LuaFileFacts.Field] = []
    }

    private(set) var classes: [Class] = []
    private(set) var aliases: [(name: String, range: SourceRange, text: String)] = []
    private(set) var types: [String] = []
    private(set) var parameters: [String: [String]] = [:]
    /// The classes of the first value that a function gives back.
    private(set) var returnTypes: [String] = []
    private(set) var description: String?

    private static let line = TextPattern(#"^---\s*@(\w+)\s*(.*)$"#)
    private static let named = TextPattern(#"^(?:\((?:exact|partial|key)\)\s*)?(?:private\s+|public\s+|protected\s+|package\s+)?([\w.*-]+)\??\s*(.*)$"#)

    init(_ lines: [CodeToken]) {
        var text: [String] = []
        for token in lines {
            guard let groups = Self.line.captureGroups(in: token.text).first else {
                text.append(String(token.text.dropFirst(token.text.hasPrefix("--- ") ? 4 : 3)))
                continue
            }
            read(groups[0], groups[1], in: token)
        }
        let description = text.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        self.description = description.isEmpty ? nil : description
    }

    private mutating func read(_ tag: String, _ rest: String, in token: CodeToken) {
        let parts = Self.named.captureGroups(in: rest).first ?? ["", ""]
        func range(of name: String) -> SourceRange {
            let place = (token.text as NSString).range(of: name, options: [], range: NSRange(location: 4, length: max(0, token.range.length - 4)))
            let start = place.location == NSNotFound ? 0 : place.location
            return SourceRange(
                offset: token.range.offset + start, length: name.utf16.count, line: token.range.line, column: token.range.column + start
            )
        }
        switch tag {
        case "class", "enum":
            guard !parts[0].isEmpty else { return }
            let parents = parts[1].hasPrefix(":") ? parts[1].dropFirst().split(separator: ",").flatMap { Self.names(in: String($0)) } : []
            classes.append(Class(name: parts[0], range: range(of: parts[0]), parents: parents))
        case "field":
            guard !classes.isEmpty, !parts[0].isEmpty else { return }
            classes[classes.count - 1].fields.append(LuaFileFacts.Field(
                name: parts[0], range: range(of: parts[0]), types: Self.names(in: Self.typeText(parts[1]))
            ))
        case "alias":
            if !parts[0].isEmpty { aliases.append((parts[0], range(of: parts[0]), token.text)) }
        case "type":
            types += Self.names(in: Self.typeText(rest))
        case "param":
            parameters[parts[0]] = Self.names(in: Self.typeText(parts[1]))
        case "return":
            if returnTypes.isEmpty { returnTypes = Self.names(in: Self.typeText(rest)) }
        default:
            return
        }
    }

    /// The type at the start of a line, without the comment after it.
    private static func typeText(_ text: String) -> String {
        var depth = 0
        for index in text.indices {
            let character = text[index]
            if "<({".contains(character) { depth += 1 }
            if ">)}".contains(character) { depth -= 1 }
            // `Order | nil` goes on after a blank.
            let isJoined = text[text.index(after: index)...].first.map { "|:,".contains($0) } == true || "|:,".contains(text[..<index].last ?? "x")
            if character.isWhitespace, depth <= 0, !isJoined { return String(text[..<index]) }
            if character == ",", depth <= 0 { return String(text[..<index]) }
        }
        return text
    }

    /// The classes in `Order?`, `Order|nil` and `Order<Item>`. An `Order[]` is a list, and what is in it is not the value.
    private static func names(in type: String) -> [String] {
        type.split(separator: "|").compactMap { part in
            let name = part.trimmingCharacters(in: CharacterSet(charactersIn: " ?()")).prefix { $0 != "<" }
            guard !name.isEmpty, !name.contains(where: { "[]{}\"'(),: ".contains($0) }), !basicTypes.contains(String(name)) else { return nil }
            return String(name)
        }
    }

    private static let basicTypes: Set<String> = [
        "any", "boolean", "fun", "function", "integer", "lightuserdata", "nil", "number", "self", "string", "table", "thread", "unknown",
        "userdata", "void",
    ]
}

extension LuaIndexer {
    /// Ties the class above a statement to the table that the statement makes.
    mutating func attach(_ annotations: LuaAnnotations, to table: String?) {
        for found in annotations.classes { attached[found.range.offset] = table }
    }

    /// Declares the classes and aliases of every annotation in the file, also of those above nothing.
    mutating func declareClasses() {
        for lines in documentation.sorted(by: { $0.key < $1.key }).map(\.value) {
            let annotations = LuaAnnotations(lines)
            for found in annotations.classes {
                facts.classes.append(LuaFileFacts.Class(
                    name: found.name, range: found.range, parents: found.parents, table: attached[found.range.offset]
                ))
                facts.fields[found.name, default: []] += found.fields
                declare(
                    found.name, at: found.range, as: .class, signature: "---@class \(found.name)", documentation: annotations.description,
                    conformances: found.parents
                )
                for field in found.fields {
                    declare(
                        field.name, at: field.range, as: .property, in: found.name,
                        signature: "---@field \(field.name) \(field.types.joined(separator: "|"))"
                    )
                }
            }
            for alias in annotations.aliases { declare(alias.name, at: alias.range, as: .typeAlias, signature: alias.text) }
        }
    }
}
