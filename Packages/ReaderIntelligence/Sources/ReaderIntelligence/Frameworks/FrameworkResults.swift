import Foundation

/// What the functions of frameworks return, by the names the rule packs give.
struct FrameworkResults: Sendable, Equatable {
    static let none = FrameworkResults([])

    private var types: [LanguageID: [String: String]] = [:]

    init(_ rules: [FrameworkResultRule]) {
        for rule in rules {
            for callee in rule.callees { types[rule.language, default: [:]][callee] = rule.type }
        }
    }

    /// The type that calling `function` gives, or `nil` when no pack says. A rule for the function itself
    /// outranks one for everything in its type.
    func type(returnedBy function: String, in language: LanguageID) -> String? {
        guard let types = types[language] else { return nil }
        if let type = types[function] { return type }
        let name = SymbolTable.baseName(of: function)
        return types["\(function.dropLast(name.count))*"]
    }
}
