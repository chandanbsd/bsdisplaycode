import Foundation

/// Colors a format whose tokens one regular expression can tell apart. Each capture group has a role, and
/// the first group that took part in a match decides its color.
struct PatternHighlighter: Sendable {
    let pattern: TextPattern
    let roles: [SyntaxRole]

    func highlight(_ source: String) -> [HighlightSpan] {
        pattern.matches(in: source).compactMap { match in
            for (index, role) in roles.enumerated() {
                let range = match.range(at: index + 1)
                guard range.location != NSNotFound else { continue }
                return HighlightSpan(offset: range.location, length: range.length, role: role)
            }
            return nil
        }
    }

    /// A string followed by a colon is a key.
    static let json = PatternHighlighter(
        pattern: TextPattern(
            #"("(?:\\.|[^"\\])*")(?=\s*:)|("(?:\\.|[^"\\])*")|\b(true|false|null)\b|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)"#
        ),
        roles: [.identifier, .string, .keyword, .number]
    )

    static let xml = PatternHighlighter(
        pattern: TextPattern(#"(<!--[\s\S]*?-->)|(</?[A-Za-z_][A-Za-z0-9_.:-]*)|("(?:[^"\\]|\\.)*")"#),
        roles: [.comment, .keyword, .string]
    )
}
