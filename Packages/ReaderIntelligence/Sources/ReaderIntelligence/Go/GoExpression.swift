import Foundation

/// The part of a Go expression that says where a value comes from, written as short text:
///
/// - `a` is a name and `<[]Order>` any value of a type that is written out, such as `[]Order{}`.
/// - `.items` is a member, `()` a call and `[]` what an index gives.
/// - `#1` is the second of several results, `@0` and `@1` the key and value that `range` gives, and `<-` what a
///   channel gives.
///
/// `&`, `*` and parentheses are left out, because they do not change where a member is declared.
struct GoExpression: Hashable, Sendable {
    enum Base: Hashable, Sendable {
        case name(String)
        case value(type: String)
    }

    enum Step: Hashable, Sendable {
        case member(String)
        case call
        case indexed
        case result(Int)
        case ranged(Int)
        case received
    }

    let base: Base
    let steps: [Step]

    init?(_ text: String) {
        var rest = text[...]
        if rest.first == "<", !rest.hasPrefix("<-") {
            guard let end = Self.closingAngle(in: rest) else { return nil }
            base = .value(type: String(rest[rest.index(after: rest.startIndex)..<end]))
            rest = rest[rest.index(after: end)...]
        } else {
            let name = Self.takeName(from: &rest)
            guard !name.isEmpty else { return nil }
            base = .name(name)
        }
        var steps: [Step] = []
        while !rest.isEmpty {
            guard let step = Self.takeStep(from: &rest) else { return nil }
            steps.append(step)
        }
        self.steps = steps
    }

    private static func takeStep(from rest: inout Substring) -> Step? {
        for (text, step) in [("()", Step.call), ("[]", .indexed), ("<-", .received)] where rest.hasPrefix(text) {
            rest = rest.dropFirst(2)
            return step
        }
        guard let mark = rest.popFirst() else { return nil }
        let name = takeName(from: &rest)
        switch mark {
        case ".": return name.isEmpty ? nil : .member(name)
        case "#": return Int(name).map(Step.result)
        case "@": return Int(name).map(Step.ranged)
        default: return nil
        }
    }

    private static func takeName(from rest: inout Substring) -> String {
        let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        rest = rest[name.endIndex...]
        return String(name)
    }

    /// The `>` that ends a written type. A type has no other `>`, since channels are written `chan T`.
    private static func closingAngle(in text: Substring) -> Substring.Index? { text.firstIndex(of: ">") }
}

/// A written type: `*Order`, `[]Order` for slices and arrays, `map[string]Order`, `chan Order`,
/// `func(string)(Order,error)`, `(Order,error)` for several results, `orders.Page[Order]`,
/// `struct:Config.Server` for a struct whose fields are declared in that scope, and `struct@120` for one without a
/// name whose brace is at that offset.
struct GoTypeText: Hashable, Sendable {
    indirect enum Shape: Hashable, Sendable {
        case named(package: String?, name: String, arguments: [String])
        case slice(String)
        case map(key: String, value: String)
        case channel(String)
        case function(parameters: [String], results: [String])
        case tuple([String])
        case fields(scope: String)
        case unnamed(offset: Int)
    }

    let shape: Shape

    /// A pointer's members are those of what it points to, so the `*` is dropped.
    init?(_ text: String) {
        let text = String(text.drop { $0 == "*" })
        if text.hasPrefix("[]") {
            shape = .slice(String(text.dropFirst(2)))
        } else if text.hasPrefix("map["), let end = Self.close(in: text, openedAt: 3) {
            shape = .map(key: Self.slice(text, 4, end), value: Self.slice(text, end + 1, text.count))
        } else if text.hasPrefix("chan ") {
            shape = .channel(String(text.dropFirst(5)))
        } else if text.hasPrefix("func("), let end = Self.close(in: text, openedAt: 4) {
            let results = Self.slice(text, end + 1, text.count)
            shape = .function(
                parameters: Self.split(Self.slice(text, 5, end)), results: Self.split(String(results.dropFirst().dropLast()))
            )
        } else if text.hasPrefix("(") {
            shape = .tuple(Self.split(String(text.dropFirst().dropLast())))
        } else if text.hasPrefix("struct:") {
            shape = .fields(scope: String(text.dropFirst(7)))
        } else if text.hasPrefix("struct@"), let offset = Int(text.dropFirst(7)) {
            shape = .unnamed(offset: offset)
        } else {
            let name = text.prefix { $0 != "[" }
            guard let first = name.first, first.isLetter || first == "_" else { return nil }
            let parts = name.split(separator: ".").map(String.init)
            shape = .named(
                package: parts.count == 2 ? parts[0] : nil, name: parts.last ?? "",
                arguments: Self.split(String(text.dropFirst(name.count + 1).dropLast()))
            )
        }
    }

    private static func slice(_ text: String, _ start: Int, _ end: Int) -> String {
        String(text.dropFirst(start).prefix(max(0, end - start)))
    }

    private static func close(in text: String, openedAt start: Int) -> Int? {
        var depth = 0
        for (index, character) in text.enumerated().dropFirst(start) {
            if "([".contains(character) { depth += 1 }
            if ")]".contains(character) {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    /// The parts between commas that are outside any bracket.
    static func split(_ text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if "([".contains(character) { depth += 1 }
            if ")]".contains(character) { depth -= 1 }
            if character == ",", depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        return (parts + [current]).filter { !$0.isEmpty }
    }
}
