import Foundation

/// The part of a Rust expression that says where a value comes from, written as short text:
///
/// - `a::b` is a path, `a::b()` a call of it and `Order{}` a struct literal.
/// - `<Vec<Order>>` is any value of a type that is written out.
/// - `.items` is a field, `.first()` a method call, `[]` what an index gives and `*` what iterating gives.
/// - `?` is the value inside an `Option` or `Result`, `!` the error of a `Result`, and `~Event::Created#0` the first value inside a matched variant.
///
/// - `^` is what awaiting gives.
///
/// `&`, `*` and generic arguments of calls are left out, because they do not change where a member is
/// declared.
struct RustExpression: Hashable, Sendable {
    enum Base: Hashable, Sendable {
        case path([String])
        case call([String])
        case literal([String])
        case value(type: String)
    }

    enum Step: Hashable, Sendable {
        case field(String)
        case method(String)
        case indexed
        case iterated
        case unwrap
        case failure
        case awaited
        case payload(path: [String], index: Int)
    }

    let base: Base
    let steps: [Step]

    init?(_ text: String) {
        var rest = text[...]
        if rest.first == "<" {
            guard let end = Self.closingAngle(in: rest) else { return nil }
            base = .value(type: String(rest[rest.index(after: rest.startIndex)..<end]))
            rest = rest[rest.index(after: end)...]
        } else {
            let path = Self.takePath(from: &rest)
            guard !path.isEmpty else { return nil }
            if Self.take("()", from: &rest) {
                base = .call(path)
            } else if Self.take("{}", from: &rest) {
                base = .literal(path)
            } else {
                base = .path(path)
            }
        }
        var steps: [Step] = []
        while !rest.isEmpty {
            guard let step = Self.takeStep(from: &rest) else { return nil }
            steps.append(step)
        }
        self.steps = steps
    }

    private static func takeStep(from rest: inout Substring) -> Step? {
        if take("?", from: &rest) { return .unwrap }
        if take("!", from: &rest) { return .failure }
        if take("^", from: &rest) { return .awaited }
        if take("[]", from: &rest) { return .indexed }
        if take("*", from: &rest) { return .iterated }
        if take(".", from: &rest) {
            let name = takeName(from: &rest)
            guard !name.isEmpty else { return nil }
            return take("()", from: &rest) ? .method(name) : .field(name)
        }
        if take("~", from: &rest) {
            let path = takePath(from: &rest)
            guard take("#", from: &rest), let index = Int(takeName(from: &rest)) else { return nil }
            return .payload(path: path, index: index)
        }
        return nil
    }

    private static func take(_ prefix: String, from rest: inout Substring) -> Bool {
        guard rest.hasPrefix(prefix) else { return false }
        rest = rest.dropFirst(prefix.count)
        return true
    }

    private static func takeName(from rest: inout Substring) -> String {
        let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        rest = rest[name.endIndex...]
        return String(name)
    }

    private static func takePath(from rest: inout Substring) -> [String] {
        // A leading `::` names a crate, and is kept as an empty first segment.
        var path: [String] = rest.hasPrefix("::") ? [""] : [takeName(from: &rest)]
        while take("::", from: &rest) { path.append(takeName(from: &rest)) }
        return path == [""] ? [] : path
    }

    static func closingAngle(in text: Substring) -> Substring.Index? {
        var depth = 0
        for index in text.indices {
            if text[index] == "<" { depth += 1 }
            if text[index] == ">" {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }
}

/// A written type without references, lifetimes, `mut`, `dyn` and `impl`: `Arc<Vec<Order>>`, `[Order]` for slices
/// and arrays, `(A,B)` for tuples, and `A+B` for bounds.
struct RustTypeText: Hashable, Sendable {
    enum Shape: Hashable, Sendable {
        case path([String], arguments: [String])
        case slice(String)
        case tuple([String])
    }

    let shape: Shape

    init?(_ text: String) {
        // Members come from any of several bounds, so a caller that needs them all splits them first.
        let text = Self.split(text, at: "+").first ?? text
        if text.hasPrefix("[") {
            shape = .slice(String(text.dropFirst().dropLast()))
        } else if text.hasPrefix("(") {
            shape = .tuple(Self.split(String(text.dropFirst().dropLast()), at: ","))
        } else {
            let name = text.prefix { $0 != "<" }
            guard !name.isEmpty else { return nil }
            let arguments = text.dropFirst(name.count + 1).dropLast()
            shape = .path(
                name.components(separatedBy: "::"),
                // `Item=T` fixes an associated type, which is what iterating gives.
                arguments: Self.split(String(arguments), at: ",").map { argument in
                    argument.range(of: "=").map { String(argument[$0.upperBound...]) } ?? argument
                }
            )
        }
    }

    /// The parts of a list whose separator is outside any bracket.
    static func split(_ text: String, at separator: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if "<([".contains(character) { depth += 1 }
            if ">)]".contains(character) { depth -= 1 }
            if character == separator, depth == 0 {
                parts.append(current)
                current = ""
            } else {
                current.append(character)
            }
        }
        return (parts + [current]).filter { !$0.isEmpty }
    }
}
