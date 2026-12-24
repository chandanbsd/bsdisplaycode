import Foundation

// `#[...]` and what else stands before an item.
extension RustIndexer {
    /// Attributes the compiler defines. They name nothing a reader can open.
    private static let compilerAttributes: Set<String> = [
        "allow", "automatically_derived", "cfg", "cold", "deny", "deprecated", "diagnostic", "expect", "export_name",
        "feature", "forbid", "global_allocator", "ignore", "inline", "link", "link_name", "link_section",
        "macro_export", "macro_use", "must_use", "no_implicit_prelude", "no_main", "no_mangle", "no_std",
        "non_exhaustive", "panic_handler", "proc_macro", "proc_macro_attribute", "recursion_limit", "repr", "rustfmt",
        "should_panic", "stable", "target_feature", "test", "track_caller", "unstable", "used", "warn", "windows_subsystem",
    ]
    private static let qualifiers: Set<String> = ["async", "const", "default", "extern", "safe", "unsafe"]
    private static let qualifiedItems: Set<String> = ["fn", "impl", "trait", "type", "mod", "static"]

    /// Reads documentation, attributes, visibility and words such as `async`, and returns where the item starts.
    mutating func readPrefix(at start: Int, limit: Int) -> (Prefix, Int) {
        var prefix = Prefix()
        var index = start
        while index < limit {
            if let text = documentation(at: index) { prefix.documentation.append(text) }
            if list.isAt(index, "#") {
                let bracket = list.isAt(index + 1, "!") ? index + 2 : index + 1
                guard list.isAt(bracket, "[") else { break }
                let close = list.close(of: bracket, limit: limit)
                readAttribute(bracket + 1..<max(close, bracket + 1), into: &prefix)
                index = close + 1
            } else if list.isAt(index, "pub") {
                prefix.modifiers.append("pub")
                index = list.isAt(index + 1, "(") ? list.close(of: index + 1, limit: limit) + 1 : index + 1
            } else if let next = endOfQualifier(at: index) {
                prefix.modifiers.append(list.text(index))
                index = next
            } else {
                break
            }
        }
        return (prefix, min(index, limit))
    }

    /// Where the item goes on when the word at `index` only qualifies it: `const` in `const fn`, but not in
    /// `const LIMIT: usize`.
    private func endOfQualifier(at index: Int) -> Int? {
        guard Self.qualifiers.contains(list.text(index)), list.kind(index) != .string else { return nil }
        let next = list.isAt(index, "extern") && list.kind(index + 1) == .string ? index + 2 : index + 1
        let isFollowed = Self.qualifiedItems.contains(list.text(next)) || list.isAt(next, "extern")
            || (Self.qualifiers.contains(list.text(next)) && endOfQualifier(at: next) != nil)
        return isFollowed ? next : nil
    }

    private mutating func readAttribute(_ range: Range<Int>, into prefix: inout Prefix, isConditional: Bool = false) {
        guard let first = range.first, !stack.isLow else { return }
        // `#[unsafe(no_mangle)]` wraps another attribute.
        if list.isAt(first, "unsafe"), list.isAt(first + 1, "(") {
            readAttribute(first + 2..<list.close(of: first + 1, limit: range.upperBound), into: &prefix)
            return
        }
        guard list.isIdentifier(first) else { return }
        let nameEnd = (first..<range.upperBound).first { !list.isAt($0, "::") && !list.isIdentifier($0) } ?? range.upperBound
        let arguments = list.isAt(nameEnd, "(")
            ? nameEnd + 1..<max(nameEnd + 1, list.close(of: nameEnd, limit: range.upperBound)) : nil
        let value = list.isAt(nameEnd, "=") && list[nameEnd + 1 < range.upperBound ? nameEnd + 1 : nameEnd].isRustString
            ? list[nameEnd + 1].rustStringContents : nil

        switch list.text(first) {
        case "doc":
            if let value { prefix.documentation.append(value.trimmingCharacters(in: .whitespaces)) }
        case "path":
            if isConditional { prefix.conditionalModulePaths += [value].compactMap { $0 } } else { prefix.modulePath = value }
        case "derive":
            readDerives(arguments ?? nameEnd..<nameEnd, into: &prefix)
        case "cfg_attr":
            for part in list.splitAtCommas(arguments ?? nameEnd..<nameEnd).dropFirst() {
                readAttribute(part, into: &prefix, isConditional: true)
            }
        case "proc_macro_derive":
            // The macro is used by the name in the attribute, and not by its function's name.
            if let name = arguments?.first, list.isIdentifier(name) { declare(name, as: .macro, Prefix(modifiers: ["pub"])) }
        case let name where Self.compilerAttributes.contains(name) && nameEnd == first + 1:
            prefix.modifiers.append("#[\(sourceText(range, limit: 80))]")
        default:
            prefix.modifiers.append("#[\(sourceText(range, limit: 80))]")
            _ = readPath(at: first, limit: nameEnd, as: .macroUse)
            if let arguments { recordAttributeCall(named: first..<nameEnd, arguments: arguments, into: &prefix) }
        }
    }

    private mutating func readDerives(_ range: Range<Int>, into prefix: inout Prefix) {
        for part in list.splitAtCommas(range) {
            prefix.derives.append(readPath(at: part.lowerBound, limit: part.upperBound, as: .macroUse).text)
        }
    }

    /// `#[get("/orders")]` and `#[serde(with = "timestamps")]` say the same kinds of things a call does.
    private mutating func recordAttributeCall(named name: Range<Int>, arguments: Range<Int>, into prefix: inout Prefix) {
        let parts = list.splitAtCommas(arguments)
        let strings = parts.enumerated().compactMap { position, part -> CallArgument? in
            let last = part.upperBound - 1
            guard list[last].isRustString else { return nil }
            let isLabelled = part.count == 3 && list.isIdentifier(part.lowerBound) && list.isAt(part.lowerBound + 1, "=")
            guard isLabelled || part.count == 1 else { return nil }
            return CallArgument(
                index: position, label: isLabelled ? list.text(part.lowerBound) : nil, kind: .string,
                value: list[last].rustStringContents, range: list[last].range
            )
        }
        guard !strings.isEmpty else { return }
        prefix.callSites.append(facts.callSites.count)
        facts.callSites.append(CallSite(
            callee: name.map(list.text).joined(), calleeRange: list[name.upperBound - 1].range, scope: scope.name,
            arguments: strings, argumentCount: parts.count
        ))
    }
}
