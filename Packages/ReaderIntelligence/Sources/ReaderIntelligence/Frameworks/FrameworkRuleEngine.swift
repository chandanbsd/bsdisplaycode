import Foundation

/// The framework rule packs in use, and the conventions they establish between literals and files.
public struct FrameworkRuleEngine: Sendable {
    public static let builtInPacks = AppleFrameworkPacks.all + PythonFrameworkPacks.all + RustFrameworkPacks.all
        + GoFrameworkPacks.all + ElixirFrameworkPacks.all + LuaFrameworkPacks.all

    private static let maxPackBytes = 1 << 20

    public private(set) var packs: [FrameworkRulePack]

    public init(packs: [FrameworkRulePack] = Self.builtInPacks) {
        self.packs = packs
    }

    var relations: [FrameworkRelationRule] { packs.flatMap(\.relations) }
    var results: FrameworkResults {
        FrameworkResults(packs.flatMap(\.results), imports: packs.flatMap(\.imports), scopes: packs.flatMap(\.scopes))
    }

    // MARK: - Packs

    /// Reads a pack from JSON, checks it and adds it, replacing an imported pack with the same identifier.
    @discardableResult
    public mutating func importPack(from data: Data) throws(FrameworkRuleValidationError) -> FrameworkRulePack {
        guard data.count <= Self.maxPackBytes else {
            throw FrameworkRuleValidationError("Rule packs must be 1 MB or smaller.")
        }
        let pack: FrameworkRulePack
        do {
            // A file cannot claim to be built in, whatever its `origin` says.
            pack = try JSONDecoder().decode(FrameworkRulePack.self, from: data).withOrigin(.userImported)
        } catch {
            throw FrameworkRuleValidationError("Invalid framework rule pack JSON: \(error.localizedDescription)")
        }
        guard !packs.contains(where: { $0.id == pack.id && $0.origin == .builtIn }) else {
            throw FrameworkRuleValidationError("A built-in framework already uses this identifier.")
        }
        let issues = FrameworkRuleValidator.issues(in: pack)
        guard issues.isEmpty else { throw FrameworkRuleValidationError(issues.joined(separator: " ")) }
        packs.removeAll { $0.id == pack.id }
        packs.append(pack)
        return pack
    }

    /// Removes an imported pack. Built-in packs stay.
    public mutating func removePack(id: String) {
        packs.removeAll { $0.id == id && $0.origin != .builtIn }
    }

    /// The packs for frameworks a workspace uses. An imported pack always applies, because the reader chose it.
    public func detectFrameworks(workspaceFiles: [String], imports: Set<String> = []) -> [FrameworkRulePack] {
        let paths = workspaceFiles.map { $0.lowercased() }
        let names = Set(paths.map { ($0 as NSString).lastPathComponent })
        return packs.filter { pack in
            let detection = pack.detection
            return pack.origin != .builtIn
                || detection.fileNames.contains { names.contains($0.lowercased()) }
                || detection.importNames.contains(where: imports.contains)
                || detection.pathSuffixes.contains { suffix in paths.contains { $0.hasSuffix(suffix.lowercased()) } }
        }
    }

    // MARK: - Conventions

    /// Where a call such as `Image("Logo")` leads, or `nil` when no rule is about it, so ordinary symbol lookup can
    /// go on. A rule that matches has the last word, even when it finds nothing.
    public func destination(
        of call: FrameworkCallSite, language: LanguageID, workspaceFiles: [String]
    ) -> NavigationOutcome? {
        let matching = packs.flatMap(\.rules).filter { rule in
            rule.languages.contains(language) && rule.callName == call.callName
                && (rule.argumentLabel == nil || rule.argumentLabel == call.argumentLabel)
        }
        guard !matching.isEmpty else { return nil }
        guard let value = call.literalValue, !value.isEmpty else {
            return .unresolved(
                reason: "Cannot resolve '\(call.callName)' because its argument is computed or not a string literal."
            )
        }

        var seen: Set<String> = []
        var targets: [NavigationTarget] = []
        do throws(WorkspacePathPattern.UnsafeValue) {
            for rule in matching {
                for template in rule.targetPatterns {
                    let pattern = try WorkspacePathPattern(template, value: value, transforms: rule.transforms)
                    targets += pattern.matches(in: workspaceFiles).filter { seen.insert($0).inserted }.map {
                        NavigationTarget(
                            resource: $0, ruleID: rule.id, description: rule.description, destinationKind: rule.destinationKind
                        )
                    }
                }
            }
        } catch {
            return .unresolved(reason: error.reason)
        }

        let written = "\(call.callName)(\"\(value)\")"
        switch targets.count {
        case 0: return .unresolved(reason: "No matching file was found in the workspace for '\(written)'.")
        case 1: return .resolved(targets[0])
        default:
            return .ambiguous(
                targets.sorted { $0.filePath < $1.filePath }, reason: "Found \(targets.count) framework matches for '\(written)'."
            )
        }
    }
}
