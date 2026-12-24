import Foundation

/// Colors a format whose tokens one regular expression can tell apart. Each capture group has a role, and
/// the first group that took part in a match decides its color. A group that only helps to match has none.
struct PatternHighlighter: Sendable {
    let pattern: TextPattern
    let roles: [SyntaxRole?]

    func highlight(_ source: String) -> [HighlightSpan] {
        pattern.matches(in: source).compactMap { match in
            for (index, role) in roles.enumerated() {
                let range = match.range(at: index + 1)
                guard range.location != NSNotFound, let role else { continue }
                return HighlightSpan(offset: range.location, length: range.length, role: role)
            }
            return nil
        }
    }

    /// A string followed by a colon is a key. Some tools allow comments.
    static let json = PatternHighlighter(
        pattern: TextPattern(
            #"("(?:\\.|[^"\\])*")(?=\s*:)|("(?:\\.|[^"\\])*")|\b(true|false|null)\b|(-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)|(//[^\n]*|/\*[\s\S]*?\*/)"#
        ),
        roles: [.identifier, .string, .keyword, .number, .comment]
    )

    /// Terraform and other HCL: a word that starts a line opens a block or names an argument.
    static let hcl = PatternHighlighter(
        pattern: TextPattern(
            #"(#[^\n]*|//[^\n]*|/\*[\s\S]*?\*/)|(<<-?(\w+)\n[\s\S]*?\n\s*\3\b|"(?:\\.|[^"\\\n])*")|^\s*([\w-]+)(?=\s*=[^=>])|^\s*([\w-]+)(?=[^=\n(]*\{)|\b(true|false|null)\b|\b(\d+(?:\.\d+)?)\b"#,
            options: .anchorsMatchLines
        ),
        roles: [.comment, .string, nil, .identifier, .keyword, .keyword, .number]
    )

    /// Shell scripts. A `#` starts a comment only after a blank, and a heredoc is a string.
    static let shell = PatternHighlighter(
        pattern: TextPattern(
            #"((?<![^\s;|&(])#[^\n]*)|(<<-?\s*(["']?)(\w+)\3[^\n]*\n[\s\S]*?\n\s*\4\b|"(?:\\.|[^"\\])*"|'[^']*')|(\$\{[^}\n]*\}|\$[A-Za-z_]\w*|\$[0-9@*#?$!-])|^\s*((?:function\s+)?[\w-]+)(?=\s*\(\))|(?<![\w./-])(if|then|else|elif|fi|for|while|until|do|done|case|esac|in|select|return|exit|break|continue)(?![\w./=-])|(?<![\w./-])(export|local|readonly|declare|function|source|set|unset|alias|eval|exec|trap|shift)(?![\w./=-])"#,
            options: .anchorsMatchLines
        ),
        roles: [.comment, .string, nil, nil, .identifier, .method, .controlKeyword, .keyword]
    )

    /// Makefiles: variables, targets, conditions and the names that are assigned.
    static let makefile = PatternHighlighter(
        pattern: TextPattern(
            #"((?<!\\)#[^\n]*)|(\$\([^)\n]*\)|\$\{[^}\n]*\}|\$[@<^+?*%])|^(-?include|ifeq|ifneq|ifdef|ifndef|else|endif|define|endef|export|override|unexport|vpath)\b|^([\w.-]+)(?=\s*(?:[:?+!]|::)?=)|^([^\s:#=][^:#=\n]*)(?=:(?!=))|("(?:\\.|[^"\\\n])*"|'[^'\n]*')"#,
            options: .anchorsMatchLines
        ),
        roles: [.comment, .identifier, .directive, .identifier, .method, .string]
    )

    static let xml = PatternHighlighter(
        pattern: TextPattern(#"(<!--[\s\S]*?-->)|(</?[A-Za-z_][A-Za-z0-9_.:-]*)|("(?:[^"\\]|\\.)*")"#),
        roles: [.comment, .keyword, .string]
    )
}
