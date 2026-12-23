import Foundation

/// Evaluates built-in, community, and user-imported declarative framework rule packs.
/// Enforces path confinement inside the authorized workspace and never executes code.
public struct FrameworkRuleEngine: Sendable {
    public private(set) var packs: [FrameworkRulePack]

    public init(packs: [FrameworkRulePack] = Self.builtInPacks) {
        self.packs = packs
    }

    /// Validates a rule pack for schema, identifier safety, and path traversal constraints.
    public static func validate(_ pack: FrameworkRulePack) -> [FrameworkRuleValidationError] {
        var errors: [FrameworkRuleValidationError] = []

        if !FrameworkRulePack.supportedSchemaVersions.contains(pack.schemaVersion) {
            errors.append(FrameworkRuleValidationError(
                "Unsupported rule pack schema version \(pack.schemaVersion). Expected \(FrameworkRulePack.supportedSchemaVersions.lowerBound) or \(FrameworkRulePack.supportedSchemaVersions.upperBound)."
            ))
        }
        if pack.schemaVersion < 2 && !pack.relations.isEmpty {
            errors.append(FrameworkRuleValidationError("Rule pack '\(pack.id)' uses relations, which need schema version 2."))
        }
        if pack.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(FrameworkRuleValidationError("Rule pack 'id' must not be empty."))
        }
        if pack.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(FrameworkRuleValidationError("Rule pack 'displayName' must not be empty."))
        }
        if pack.rules.isEmpty && pack.relations.isEmpty {
            errors.append(FrameworkRuleValidationError("Rule pack '\(pack.id)' must define at least one rule."))
        }

        var seenRuleIDs: Set<String> = []
        errors.append(contentsOf: validateRelations(pack.relations, seenIDs: &seenRuleIDs))
        for rule in pack.rules {
            if rule.id.isEmpty || !seenRuleIDs.insert(rule.id).inserted {
                errors.append(FrameworkRuleValidationError("Rule '\(rule.id)' must have a unique non-empty id."))
            }
            if rule.callName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                errors.append(FrameworkRuleValidationError("Rule '\(rule.id)' must specify a non-empty callName."))
            }
            if rule.callName.contains(where: { !$0.isLetter && !$0.isNumber && $0 != "_" && $0 != "." }) {
                errors.append(FrameworkRuleValidationError(
                    "Rule '\(rule.id)' callName '\(rule.callName)' contains disallowed characters."
                ))
            }
            if rule.languages.isEmpty {
                errors.append(FrameworkRuleValidationError("Rule '\(rule.id)' must specify at least one language."))
            }
            if rule.targetPatterns.isEmpty {
                errors.append(FrameworkRuleValidationError("Rule '\(rule.id)' must specify at least one target pattern."))
            }
            for pattern in rule.targetPatterns {
                if let issue = validatePattern(pattern) {
                    errors.append(FrameworkRuleValidationError("Rule '\(rule.id)' target pattern '\(pattern)': \(issue)"))
                }
            }
        }
        return errors
    }

    private static let allowedRelationSymbolKinds: Set<SymbolKind> = [.class, .struct, .enum, .protocol, .function, .variable, .module]

    private static func validateRelations(
        _ relations: [FrameworkRelationRule], seenIDs: inout Set<String>
    ) -> [FrameworkRuleValidationError] {
        var errors: [FrameworkRuleValidationError] = []
        func fail(_ rule: FrameworkRelationRule, _ message: String) {
            errors.append(FrameworkRuleValidationError("Relation '\(rule.id)' \(message)"))
        }
        func isName(_ text: String, dots: Bool) -> Bool {
            !text.isEmpty && text.count <= 200
                && text.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || (dots && $0 == ".") }
                && !text.hasPrefix(".") && !text.hasSuffix(".") && !text.contains("..")
        }
        func isValid(_ selector: FrameworkArgumentSelector) -> Bool {
            guard selector.index != nil || selector.label != nil else { return false }
            if let index = selector.index, !(0...16).contains(index) { return false }
            if let label = selector.label, !isName(label, dots: false) { return false }
            return true
        }

        if relations.count > 200 { errors.append(FrameworkRuleValidationError("A rule pack may define at most 200 relations.")) }
        for rule in relations {
            if rule.id.isEmpty || !seenIDs.insert(rule.id).inserted { fail(rule, "must have a unique non-empty id.") }
            if rule.description.count > 200 { fail(rule, "description must be at most 200 characters.") }
            if rule.callees.isEmpty { fail(rule, "must name at least one callee.") }
            for callee in rule.callees where !isName(callee, dots: true) {
                fail(rule, "callee '\(callee)' must be a dotted name of letters, digits and underscores.")
            }
            if !isValid(rule.argument) { fail(rule, "must select an argument by index (0 to 16) or keyword.") }
            if let handler = rule.handlerArgument, !isValid(handler) { fail(rule, "handlerArgument must select an argument by index (0 to 16) or keyword.") }
            for suffix in rule.stripSuffixes where !suffix.hasPrefix(".") || !isName(String(suffix.dropFirst()), dots: false) {
                fail(rule, "stripSuffixes entry '\(suffix)' must be a dot and a name.")
            }
            if let label = rule.routeLabel, !isName(label, dots: false) { fail(rule, "routeLabel must be a keyword name.") }
            if rule.kind == .resource {
                if rule.targetPatterns.isEmpty { fail(rule, "needs at least one target pattern.") }
                for pattern in rule.targetPatterns {
                    if let issue = validatePattern(pattern) { fail(rule, "target pattern '\(pattern)': \(issue)") }
                }
            }
            if rule.kind == .symbol {
                if rule.symbolKinds.isEmpty { fail(rule, "needs at least one symbol kind.") }
                if rule.symbolKinds.contains(where: { !allowedRelationSymbolKinds.contains($0) }) { fail(rule, "names a symbol kind that cannot be a target.") }
            }
        }
        return errors
    }

    private static func validatePattern(_ pattern: String) -> String? {
        if pattern.utf8.count > 512 || pattern.filter({ $0 == "*" }).count > 8 {
            return "must be at most 512 bytes and contain at most eight wildcard characters."
        }
        if pattern.isEmpty { return "must not be empty." }
        if pattern.hasPrefix("/") || pattern.hasPrefix("\\") { return "must be relative to the workspace." }
        if pattern.contains("://") { return "network URLs are not allowed." }
        let components = pattern.split(separator: "/", omittingEmptySubsequences: false)
        if components.contains("..") { return "parent directory traversal ('..') is not allowed." }
        if pattern.contains("\\") { return "use forward slashes in path patterns." }
        return nil
    }

    /// Parses and validates a JSON-encoded rule pack before importing it.
    public mutating func importPack(from data: Data, origin: FrameworkRuleOrigin = .userImported) throws -> FrameworkRulePack {
        guard data.count <= 1_048_576 else {
            throw FrameworkRuleValidationError("Rule packs must be 1 MB or smaller.")
        }
        let decoded: FrameworkRulePack
        do {
            decoded = try JSONDecoder().decode(FrameworkRulePack.self, from: data)
        } catch {
            throw FrameworkRuleValidationError("Invalid framework rule pack JSON: \(error.localizedDescription)")
        }
        guard !packs.contains(where: { $0.id == decoded.id && $0.origin == .builtIn }) else {
            throw FrameworkRuleValidationError("A built-in framework already uses this identifier.")
        }
        let normalized = FrameworkRulePack(
            schemaVersion: decoded.schemaVersion,
            id: decoded.id,
            displayName: decoded.displayName,
            origin: origin,
            license: decoded.license,
            detection: decoded.detection,
            rules: decoded.rules,
            relations: decoded.relations
        )
        let issues = Self.validate(normalized)
        if !issues.isEmpty {
            throw FrameworkRuleValidationError(issues.map(\.message).joined(separator: " "))
        }
        packs.removeAll { $0.id == normalized.id }
        packs.append(normalized)
        return normalized
    }

    @discardableResult
    public mutating func removePack(id: String) -> Bool {
        let before = packs.count
        packs.removeAll { $0.id == id && $0.origin != .builtIn }
        return packs.count != before
    }

    /// Detects active framework packs based on workspace file paths and imported module names.
    public func detectFrameworks(workspaceFiles: [String], imports: Set<String> = []) -> [FrameworkRulePack] {
        let fileNames = Set(workspaceFiles.map { ($0 as NSString).lastPathComponent.lowercased() })
        return packs.filter { pack in
            if pack.origin == .userImported || pack.origin == .community { return true }
            let detection = pack.detection
            if detection.fileNames.contains(where: { fileNames.contains($0.lowercased()) }) { return true }
            if detection.pathSuffixes.contains(where: { suffix in
                let lower = suffix.lowercased()
                return workspaceFiles.contains { $0.lowercased().hasSuffix(lower) }
            }) { return true }
            if detection.importNames.contains(where: { imports.contains($0) }) { return true }
            return false
        }
    }

    /// Resolves a literal call site like `Image("Logo")` or `render("dashboard")` against workspace files.
    /// Non-literal / computed arguments stay unresolved by design.
    public func resolve(
        callName: String,
        argumentLabel: String? = nil,
        literalValue: String?,
        language: LanguageID,
        workspaceFiles: [String]
    ) -> NavigationOutcome {
        resolveIfApplicable(callName: callName, argumentLabel: argumentLabel, literalValue: literalValue,
                            language: language, workspaceFiles: workspaceFiles)
            ?? .unresolved(reason: "No framework rule matches '\(callName)'.")
    }

    /// nil lets the caller continue with normal symbol lookup. A matching rule's
    /// diagnostic is a final outcome and must not be parsed to decide control flow.
    public func resolveIfApplicable(
        callName: String, argumentLabel: String?, literalValue: String?,
        language: LanguageID, workspaceFiles: [String]
    ) -> NavigationOutcome? {
        let matchingRules = packs
            .flatMap(\.rules)
            .filter { rule in
                rule.languages.contains(language)
                    && rule.callName == callName
                    && (rule.argumentLabel == nil || rule.argumentLabel == argumentLabel)
            }

        guard !matchingRules.isEmpty else { return nil }

        guard let rawValue = literalValue, !rawValue.isEmpty else {
            return .unresolved(
                reason: "Cannot resolve '\(callName)' because its argument is computed or not a string literal."
            )
        }

        if rawValue.contains("*") || rawValue.contains("..") || rawValue.hasPrefix("/") || rawValue.contains("\\") {
            return .unresolved(reason: "Blocked unsafe path value '\(rawValue)' outside the workspace.")
        }

        var targets: [NavigationTarget] = []
        var seenPaths: Set<String> = []

        for rule in matchingRules {
            let transformed = apply(rule.transforms, to: rawValue)
            for pattern in rule.targetPatterns {
                let expanded = pattern.replacingOccurrences(of: "{value}", with: transformed)
                for path in match(pattern: expanded, in: workspaceFiles) where seenPaths.insert(path).inserted {
                    targets.append(NavigationTarget(
                        id: "fw:\(rule.id):\(path)",
                        title: (path as NSString).lastPathComponent,
                        subtitle: "\(rule.description) · \(path)",
                        filePath: path,
                        offset: 0,
                        line: 1,
                        symbolKind: .resource,
                        destinationKind: rule.destinationKind
                    ))
                }
            }
        }

        if targets.count == 1 {
            return .resolved(targets[0])
        }
        if targets.count > 1 {
            return .ambiguous(
                targets.sorted { $0.filePath < $1.filePath },
                reason: "Found \(targets.count) framework matches for '\(callName)(\"\(rawValue)\")'."
            )
        }
        return .unresolved(
            reason: "No matching file was found in the workspace for '\(callName)(\"\(rawValue)\")'."
        )
    }

    private func apply(_ transforms: [ValueTransform], to value: String) -> String {
        transforms.reduce(value) { current, transform in
            switch transform {
            case .identity: current
            case .dotsToSlashes: current.replacingOccurrences(of: ".", with: "/")
            case .lowercase: current.lowercased()
            case .uppercase: current.uppercased()
            }
        }
    }

    private func match(pattern: String, in files: [String]) -> [String] {
        Self.glob(pattern, in: files)
    }

    /// Matches safe glob patterns (`**/` and single-segment `*`) against workspace-relative paths.
    static func glob(_ pattern: String, in files: [String]) -> [String] {
        // Converts safe glob syntax (`**/` and single-segment `*`) into a case-insensitive anchored regex.
        var regex = "^"
        var index = pattern.startIndex
        while index < pattern.endIndex {
            if pattern[index...].hasPrefix("**/") {
                regex += "(?:.*/)?"
                index = pattern.index(index, offsetBy: 3)
            } else if pattern[index] == "*" {
                regex += "[^/]*"
                index = pattern.index(after: index)
            } else {
                regex += NSRegularExpression.escapedPattern(for: String(pattern[index]))
                index = pattern.index(after: index)
            }
        }
        regex += "$"
        guard let compiled = try? NSRegularExpression(pattern: regex, options: [.caseInsensitive]) else {
            return []
        }
        return files.filter { path in
            let range = NSRange(path.startIndex..<path.endIndex, in: path)
            return compiled.firstMatch(in: path, range: range) != nil
        }
    }

    public static let builtInPacks: [FrameworkRulePack] = appleBuiltInPacks + PythonFrameworkPacks.all

    private static let appleBuiltInPacks: [FrameworkRulePack] = [
        FrameworkRulePack(
            id: "apple.swiftui",
            displayName: "SwiftUI",
            origin: .builtIn,
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["SwiftUI"]),
            rules: [
                FrameworkConventionRule(
                    id: "swiftui.image-asset",
                    description: "SwiftUI Image asset",
                    languages: [.swift],
                    callName: "Image",
                    targetPatterns: ["**/*.xcassets/**/{value}.imageset/Contents.json"],
                    destinationKind: .resource
                ),
                FrameworkConventionRule(
                    id: "swiftui.color-asset",
                    description: "SwiftUI Color asset",
                    languages: [.swift],
                    callName: "Color",
                    targetPatterns: ["**/*.xcassets/**/{value}.colorset/Contents.json"],
                    destinationKind: .resource
                ),
                FrameworkConventionRule(
                    id: "swiftui.localized-string",
                    description: "Localized string",
                    languages: [.swift],
                    callName: "String",
                    argumentLabel: "localized",
                    targetPatterns: ["**/*.xcstrings", "**/*.lproj/Localizable.strings"],
                    destinationKind: .resource
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.uikit",
            displayName: "UIKit",
            origin: .builtIn,
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["UIKit"]),
            rules: [
                FrameworkConventionRule(
                    id: "uikit.image-named",
                    description: "UIImage asset",
                    languages: [.swift, .objectiveC],
                    callName: "UIImage",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.imageset/Contents.json"],
                    destinationKind: .resource
                ),
                FrameworkConventionRule(
                    id: "uikit.color-named",
                    description: "UIColor asset",
                    languages: [.swift, .objectiveC],
                    callName: "UIColor",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.colorset/Contents.json"],
                    destinationKind: .resource
                ),
                FrameworkConventionRule(
                    id: "uikit.storyboard-name",
                    description: "UIStoryboard file",
                    languages: [.swift, .objectiveC],
                    callName: "UIStoryboard",
                    argumentLabel: "name",
                    targetPatterns: ["**/{value}.storyboard"],
                    destinationKind: .resource
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.appkit",
            displayName: "AppKit",
            origin: .builtIn,
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["AppKit"]),
            rules: [
                FrameworkConventionRule(
                    id: "appkit.image-named",
                    description: "NSImage asset",
                    languages: [.swift, .objectiveC],
                    callName: "NSImage",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.imageset/Contents.json"],
                    destinationKind: .resource
                ),
                FrameworkConventionRule(
                    id: "appkit.color-named",
                    description: "NSColor asset",
                    languages: [.swift, .objectiveC],
                    callName: "NSColor",
                    argumentLabel: "named",
                    targetPatterns: ["**/*.xcassets/**/{value}.colorset/Contents.json"],
                    destinationKind: .resource
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.foundation",
            displayName: "Foundation",
            origin: .builtIn,
            license: "Apache-2.0",
            detection: FrameworkDetection(importNames: ["Foundation"]),
            rules: [
                FrameworkConventionRule(
                    id: "foundation.localized-string",
                    description: "NSLocalizedString entry",
                    languages: [.swift, .objectiveC],
                    callName: "NSLocalizedString",
                    targetPatterns: ["**/*.xcstrings", "**/*.lproj/Localizable.strings"],
                    destinationKind: .resource
                ),
            ]
        ),
        FrameworkRulePack(
            id: "apple.coredata",
            displayName: "Core Data & SwiftData",
            origin: .builtIn,
            license: "Apache-2.0",
            detection: FrameworkDetection(
                pathSuffixes: [".xcdatamodeld", ".xcdatamodel/contents"],
                importNames: ["CoreData", "SwiftData"]
            ),
            rules: [
                FrameworkConventionRule(
                    id: "coredata.persistent-container",
                    description: "Core Data model",
                    languages: [.swift, .objectiveC],
                    callName: "NSPersistentContainer",
                    argumentLabel: "name",
                    targetPatterns: ["**/{value}.xcdatamodeld/{value}.xcdatamodel/contents"],
                    destinationKind: .resource
                ),
            ]
        ),
    ]
}
