import Foundation

/// A rule's path pattern with its `{value}` filled in: `**/` stands for any folders and `*` for part of one name.
/// Matching looks only at the workspace's own file list, so a pattern can never reach outside it.
struct WorkspacePathPattern {
    /// The transformed literal could leave the workspace or act as a pattern itself.
    struct UnsafeValue: Error {
        let value: String

        var reason: String { "Blocked unsafe path value '\(value)' outside the workspace." }
    }

    private let expression: TextPattern

    init(_ template: String, value: String, transforms: [ValueTransform]) throws(UnsafeValue) {
        guard !value.isEmpty, !value.hasPrefix("/"), !["*", "..", "\\"].contains(where: value.contains) else {
            throw UnsafeValue(value: value)
        }
        let transformed = transforms.reduce(value) { $1.apply(to: $0) }
        expression = Self.compile(template.replacingOccurrences(of: "{value}", with: transformed))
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
        }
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
