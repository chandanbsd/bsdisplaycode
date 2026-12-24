import Foundation

/// How a value is reached: where it starts, and the steps from there. `Shop.new():total()` starts at the global `Shop`.
///
/// The index keeps it as short text, one line for each part, since a large project has very many.
struct LuaExpression: Hashable, Sendable {
    enum Base: Hashable, Sendable {
        /// A local variable, by the offset where it is declared.
        case local(Int)
        case global(String)
        /// What `require("name")` gives.
        case module(String)
        /// A table or function that is written out, by its offset.
        case table(Int)
        case function(Int)
        case string
    }

    enum Step: Hashable, Sendable {
        case member(String)
        case call
    }

    var base: Base
    var steps: [Step] = []

    private static let maxSteps = 24

    init(_ base: Base, _ steps: [Step] = []) {
        self.base = base
        self.steps = steps
    }

    func adding(_ step: Step) -> LuaExpression? { steps.count < Self.maxSteps ? LuaExpression(base, steps + [step]) : nil }

    init?(_ text: String) {
        var parts = text.split(separator: "\n", omittingEmptySubsequences: false)[...]
        guard let first = parts.popFirst(), let kind = first.first else { return nil }
        let value = String(first.dropFirst())
        switch kind {
        case "L": guard let offset = Int(value) else { return nil }; base = .local(offset)
        case "T": guard let offset = Int(value) else { return nil }; base = .table(offset)
        case "F": guard let offset = Int(value) else { return nil }; base = .function(offset)
        case "G": base = .global(value)
        case "R": base = .module(value)
        case "S": base = .string
        default: return nil
        }
        steps = parts.map { $0 == "()" ? .call : .member(String($0.dropFirst())) }
    }

    var text: String {
        let first = switch base {
        case .local(let offset): "L\(offset)"
        case .table(let offset): "T\(offset)"
        case .function(let offset): "F\(offset)"
        case .global(let name): "G\(name)"
        case .module(let name): "R\(name)"
        case .string: "S"
        }
        return ([first] + steps.map { step in
            switch step {
            case .member(let name): ".\(name)"
            case .call: "()"
            }
        }).joined(separator: "\n")
    }
}

extension LuaExpression: Codable {
    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let expression = LuaExpression(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "No expression: \(text)"))
        }
        self = expression
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }
}
