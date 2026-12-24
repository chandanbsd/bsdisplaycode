import Foundation

/// Why a rule pack was refused.
public struct FrameworkRuleValidationError: LocalizedError, Hashable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}

/// Checks a rule pack before it is used. A pack comes from outside the app, so its size, names and path patterns
/// are bounded, and no pattern can point outside the workspace.
enum FrameworkRuleValidator {
    private static let maxRelations = 200
    private static let maxDescriptionLength = 200
    private static let maxNameLength = 200
    private static let maxPatternBytes = 512
    private static let maxPatternWildcards = 8
    private static let maxResults = 200
    private static let argumentIndexes = -1...16
    private static let symbolRelationTargets: Set<SymbolKind> = [
        .class, .enum, .function, .method, .module, .protocol, .struct, .typeAlias, .variable,
    ]
    /// The languages whose calls a relation can read.
    private static let relationLanguages: Set<LanguageID> = [.python, .rust, .go]

    /// Every problem in the pack, in sentences for the person who imports it. Empty when it can be used.
    static func issues(in pack: FrameworkRulePack) -> [String] {
        let versions = FrameworkRulePack.supportedSchemaVersions
        var issues: [String] = []
        if !versions.contains(pack.schemaVersion) {
            issues.append(
                "Unsupported rule pack schema version \(pack.schemaVersion). "
                    + "Expected \(versions.lowerBound) to \(versions.upperBound)."
            )
        }
        if pack.schemaVersion < 2, !pack.relations.isEmpty {
            issues.append("Rule pack '\(pack.id)' uses relations, which need schema version 2.")
        }
        let needsVersion3 = !pack.results.isEmpty || pack.relations.contains(where: \.needsVersion3)
            || pack.rules.contains { $0.transforms.contains(where: \.needsVersion3) }
        if pack.schemaVersion < 3, needsVersion3 {
            issues.append("Rule pack '\(pack.id)' uses features that need schema version 3.")
        }
        if isBlank(pack.id) { issues.append("Rule pack 'id' must not be empty.") }
        if isBlank(pack.displayName) { issues.append("Rule pack 'displayName' must not be empty.") }
        if pack.rules.isEmpty, pack.relations.isEmpty, pack.results.isEmpty {
            issues.append("Rule pack '\(pack.id)' must define at least one rule.")
        }
        if pack.relations.count > maxRelations {
            issues.append("A rule pack may define at most \(maxRelations) relations.")
        }
        if pack.results.count > maxResults {
            issues.append("A rule pack may define at most \(maxResults) results.")
        }
        for result in pack.results {
            if result.callees.isEmpty || !(result.callees + [result.type]).allSatisfy({ isQualifiedName($0, in: result.language) }) {
                issues.append("Result '\(result.type)' must name a type and at least one function.")
            }
        }

        var ids: Set<String> = []
        for relation in pack.relations {
            let hasUniqueID = !relation.id.isEmpty && ids.insert(relation.id).inserted
            issues += Self.issues(in: relation, hasUniqueID: hasUniqueID).map { "Relation '\(relation.id)' \($0)" }
        }
        for rule in pack.rules {
            let hasUniqueID = !rule.id.isEmpty && ids.insert(rule.id).inserted
            issues += Self.issues(in: rule, hasUniqueID: hasUniqueID).map { "Rule '\(rule.id)' \($0)" }
        }
        return issues
    }

    private static func issues(in rule: FrameworkConventionRule, hasUniqueID: Bool) -> [String] {
        var issues: [String] = []
        if !hasUniqueID { issues.append("must have a unique non-empty id.") }
        if isBlank(rule.callName) { issues.append("must specify a non-empty callName.") }
        if rule.callName.contains(where: { !$0.isLetter && !$0.isNumber && $0 != "_" && $0 != "." }) {
            issues.append("callName '\(rule.callName)' contains disallowed characters.")
        }
        if rule.languages.isEmpty { issues.append("must specify at least one language.") }
        return issues + patternIssues(rule.targetPatterns)
    }

    private static func issues(in relation: FrameworkRelationRule, hasUniqueID: Bool) -> [String] {
        var issues: [String] = []
        if !hasUniqueID { issues.append("must have a unique non-empty id.") }
        if relation.description.count > maxDescriptionLength {
            issues.append("description must be at most \(maxDescriptionLength) characters.")
        }
        if relation.callees.isEmpty { issues.append("must name at least one callee.") }
        if !relationLanguages.contains(relation.language) {
            issues.append("cannot read '\(relation.language)'. Use python, rust or go.")
        }
        for callee in relation.callees where !isQualifiedName(callee, in: relation.language) {
            issues.append("callee '\(callee)' must be a qualified name as \(relation.language) spells it.")
        }
        for name in relation.handlerWrappers + relation.handlerCalls + [relation.tableNameMember] where !isName(name) {
            issues.append("'\(name)' must be a name of letters, digits and underscores.")
        }
        let range = "\(argumentIndexes.lowerBound) to \(argumentIndexes.upperBound)"
        if !isValid(relation.argument) { issues.append("must select an argument by index (\(range)) or keyword.") }
        if let handler = relation.handlerArgument, !isValid(handler) {
            issues.append("handlerArgument must select an argument by index (\(range)) or keyword.")
        }
        for suffix in relation.stripSuffixes where !suffix.hasPrefix(".") || !isName(String(suffix.dropFirst())) {
            issues.append("stripSuffixes entry '\(suffix)' must be a dot and a name.")
        }
        if let label = relation.routeLabel, !isName(label) { issues.append("routeLabel must be a keyword name.") }

        switch relation.kind {
        case .resource:
            issues += patternIssues(relation.targetPatterns)
        case .symbol:
            if relation.symbolKinds.isEmpty { issues.append("needs at least one symbol kind.") }
            if !symbolRelationTargets.isSuperset(of: relation.symbolKinds) {
                issues.append("names a symbol kind that cannot be a target.")
            }
        case .module, .table, .endpoint, .route, .field:
            break
        }
        return issues
    }

    // MARK: - Parts of a rule

    private static func patternIssues(_ patterns: [String]) -> [String] {
        guard !patterns.isEmpty else { return ["must specify at least one target pattern."] }
        return patterns.compactMap { pattern in issue(in: pattern).map { "target pattern '\(pattern)': \($0)" } }
    }

    private static func issue(in pattern: String) -> String? {
        if pattern.isEmpty { return "must not be empty." }
        if pattern.utf8.count > maxPatternBytes || pattern.count(where: { $0 == "*" }) > maxPatternWildcards {
            return "must be at most \(maxPatternBytes) bytes and contain at most \(maxPatternWildcards) wildcard characters."
        }
        if pattern.hasPrefix("/") || pattern.hasPrefix("\\") { return "must be relative to the workspace." }
        if pattern.contains("://") { return "network URLs are not allowed." }
        if pattern.split(separator: "/").contains("..") { return "parent directory traversal ('..') is not allowed." }
        if pattern.contains("\\") { return "use forward slashes in path patterns." }
        return nil
    }

    private static func isValid(_ selector: FrameworkArgumentSelector) -> Bool {
        guard selector.index != nil || selector.label != nil else { return false }
        return selector.index.map(argumentIndexes.contains) ?? true && selector.label.map(isName) ?? true
    }

    private static func isName(_ text: String) -> Bool {
        !text.isEmpty && text.count <= maxNameLength && text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    private static func isDottedName(_ text: String) -> Bool {
        text.count <= maxNameLength && text.split(separator: ".", omittingEmptySubsequences: false).map(String.init).allSatisfy(isName)
    }

    /// `flask.Flask.route`, `axum::Router::route`, `github.com/gin-gonic/gin.Context.HTML` or `tag:gorm`.
    private static func isQualifiedName(_ text: String, in language: LanguageID) -> Bool {
        switch language {
        case .rust:
            return text.count <= maxNameLength && text.components(separatedBy: "::").allSatisfy(isName)
        case .go:
            let name = text.hasPrefix("tag:") ? text.dropFirst("tag:".count) : text[...]
            return !name.isEmpty && name.count <= maxNameLength
                && name.allSatisfy { $0.isLetter || $0.isNumber || "_-./~".contains($0) }
        default:
            return isDottedName(text)
        }
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
}
