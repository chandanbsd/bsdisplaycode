import Foundation

/// A rule's path pattern with its `{value}` filled in: `**/` stands for any folders and `*` for part of one name.
/// Matching looks only at the workspace's own file list, so a pattern can never reach outside it.
struct WorkspacePathPattern {
    /// The transformed literal could leave the workspace or act as a pattern itself.
    struct UnsafeValue: Error {
        let value: String

        var reason: String { "Blocked unsafe path value '\(value)' outside the workspace." }
    }

    /// What it looks for, to tell a reader: `templates/home.html`, in any folder.
    let path: String
    private let expression: TextPattern

    init(_ template: String, value: String, transforms: [ValueTransform]) throws(UnsafeValue) {
        guard !value.isEmpty, !value.hasPrefix("/"), !["*", "..", "\\"].contains(where: value.contains) else {
            throw UnsafeValue(value: value)
        }
        let transformed = transforms.reduce(value) { $1.apply(to: $0) }
        let pattern = template.replacingOccurrences(of: "{value}", with: transformed)
        path = pattern.hasPrefix("**/") ? String(pattern.dropFirst(3)) : pattern
        expression = Self.compile(pattern)
    }

    func matches(in files: [String]) -> [String] {
        files.filter(expression.matches)
    }

    private static func compile(_ pattern: String) -> TextPattern {
        var rest = pattern[...]
        var expression = "^"
        while let character = rest.first {
            if rest.hasPrefix("**/") {
                expression += "(?:.*/)?"
                rest = rest.dropFirst(3)
            } else {
                expression += character == "*" ? "[^/]*" : NSRegularExpression.escapedPattern(for: String(character))
                rest = rest.dropFirst()
            }
        }
        return TextPattern(expression + "$", options: .caseInsensitive)
    }
}

extension ValueTransform {
    func apply(to value: String) -> String {
        switch self {
        case .identity: value
        case .dotsToSlashes: value.replacingOccurrences(of: ".", with: "/")
        case .lowercase: value.lowercased()
        case .uppercase: value.uppercased()
        case .snakeCase: Self.snakeCase(value)
        case .plural: Self.plural(value)
        }
    }

    /// Words start at a capital that follows a small letter, or that ends a run of capitals: `HTTPServer` is
    /// `http_server`.
    private static func snakeCase(_ value: String) -> String {
        let characters = Array(value)
        var result = ""
        for (index, character) in characters.enumerated() {
            if character.isUppercase, index > 0, characters[index - 1] != "_" {
                let endsRun = index + 1 < characters.count && characters[index + 1].isLowercase
                if !characters[index - 1].isUppercase || endsRun { result += "_" }
            }
            result += character.lowercased()
        }
        return result
    }

    private static func plural(_ value: String) -> String {
        if ["s", "x", "z", "ch", "sh"].contains(where: value.hasSuffix) { return value + "es" }
        if value.hasSuffix("y"), let before = value.dropLast().last, !"aeiou".contains(before) {
            return value.dropLast() + "ies"
        }
        return value + "s"
    }
}

extension NavigationTarget {
    /// A file that a framework rule's literal names.
    init(resource path: String, ruleID: String, description: String, destinationKind: DestinationKind) {
        self.init(
            id: "fw:\(ruleID):\(path)", title: (path as NSString).lastPathComponent, subtitle: "\(description) · \(path)",
            filePath: path, offset: 0, line: 1, symbolKind: .resource, destinationKind: destinationKind
        )
    }
}
