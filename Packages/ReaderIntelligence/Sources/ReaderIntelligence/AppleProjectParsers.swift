import Foundation

/// Pure-data parsers for Xcode projects, workspaces, schemes, xcconfigs, SwiftPM, CocoaPods,
/// asset catalogs, and localization files. Never executes manifests, hooks, or build scripts.
public enum AppleProjectParsers {
    // MARK: - Xcode .pbxproj

    public static func parsePBXProj(_ content: String, filePath: String) -> XcodeProjectInfo {
        let blockRegex = try! NSRegularExpression(
            pattern: #"([A-F0-9a-f]{16,24})\s*(?:/\*.*?\*/\s*)?=\s*\{(.*?)\n\t\t\};"#,
            options: [.dotMatchesLineSeparators]
        )
        let ns = content as NSString
        var rawBlocks: [String: String] = [:]
        for match in blockRegex.matches(in: content, range: NSRange(location: 0, length: ns.length)) {
            let id = ns.substring(with: match.range(at: 1))
            let body = ns.substring(with: match.range(at: 2))
            rawBlocks[id] = body
        }

        // Map package product dependency ID -> productName
        var packageProductNames: [String: String] = [:]
        // Map target dependency ID -> target ID or name
        var targetDepNames: [String: String] = [:]
        // First pass for dependency metadata
        for (id, body) in rawBlocks {
            guard let isa = capture(#"isa\s*=\s*([A-Za-z0-9_]+);"#, in: body) else { continue }
            if isa == "XCSwiftPackageProductDependency",
               let product = capture(#"productName\s*=\s*"?([^";]+)"?;"#, in: body) {
                packageProductNames[id] = product
            } else if isa == "PBXTargetDependency" {
                let name = capture(#"name\s*=\s*"?([^";]+)"?;"#, in: body)
                    ?? capture(#"target\s*=\s*([A-F0-9a-f]{16,24})"#, in: body)
                if let name { targetDepNames[id] = name }
            }
        }

        var targets: [AppleTargetInfo] = []
        var configurations: [XcodeBuildConfigurationInfo] = []

        for (id, body) in rawBlocks.sorted(by: { $0.key < $1.key }) {
            guard let isa = capture(#"isa\s*=\s*([A-Za-z0-9_]+);"#, in: body) else { continue }
            if isa == "PBXNativeTarget" {
                let name = capture(#"name\s*=\s*"?([^";]+)"?;"#, in: body) ?? id
                let productType = capture(#"productType\s*=\s*"?([^";]+)"?;"#, in: body) ?? ""
                let depIDs = listIDs(named: "dependencies", in: body)
                let pkgIDs = listIDs(named: "packageProductDependencies", in: body)
                targets.append(AppleTargetInfo(
                    id: id,
                    name: name,
                    productType: productType,
                    role: targetRole(for: productType),
                    dependencies: depIDs.compactMap { targetDepNames[$0] ?? $0 },
                    packageProducts: pkgIDs.compactMap { packageProductNames[$0] ?? $0 }
                ))
            } else if isa == "XCBuildConfiguration" {
                let name = capture(#"name\s*=\s*"?([^";]+)"?;"#, in: body) ?? id
                var settings: [String: String] = [:]
                if let settingsBody = capture(#"buildSettings\s*=\s*\{(.*?)\};"#, in: body, dotAll: true) {
                    let kvRegex = try! NSRegularExpression(pattern: #"([A-Za-z0-9_]+)\s*=\s*"?([^";\n]+)"?;"#)
                    let settingsNS = settingsBody as NSString
                    for match in kvRegex.matches(in: settingsBody, range: NSRange(location: 0, length: settingsNS.length)) {
                        let key = settingsNS.substring(with: match.range(at: 1))
                        let value = settingsNS.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
                        settings[key] = value
                    }
                }
                configurations.append(XcodeBuildConfigurationInfo(id: id, name: name, settings: settings))
            }
        }

        return XcodeProjectInfo(filePath: filePath, targets: targets, configurations: configurations)
    }

    private static func targetRole(for productType: String) -> AppleTargetRole {
        let lower = productType.lowercased()
        if lower.contains("application") { return .application }
        if lower.contains("app-extension") || lower.contains("extensionkit") { return .appExtension }
        if lower.contains("bundle.unit-test") { return .unitTest }
        if lower.contains("bundle.ui-testing") { return .uiTest }
        if lower.contains("framework") { return .framework }
        if lower.contains("library") { return .library }
        if lower.contains("tool") { return .commandLineTool }
        return .other
    }

    // MARK: - .xcworkspacedata & .xcscheme

    public static func parseWorkspaceData(_ xml: String) -> [String] {
        captures(#"location\s*=\s*"(?:group|self|absolute):([^"]+)""#, in: xml)
    }

    public static func parseSchemeName(fromPath path: String) -> String {
        let file = (path as NSString).lastPathComponent
        return (file as NSString).deletingPathExtension
    }

    public static func parseSchemeBuildableNames(_ xml: String) -> [String] {
        Array(Set(captures(#"BlueprintName\s*=\s*"([^"]+)""#, in: xml))).sorted()
    }

    // MARK: - .xcconfig

    public static func parseXCConfig(_ content: String, filePath: String) -> XCConfigInfo {
        var includes: [String] = []
        var settings: [String: String] = [:]

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.components(separatedBy: "//").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#include"),
               let path = capture(#"#include\??\s+"([^"]+)""#, in: line) {
                includes.append(path)
                continue
            }
            if let eq = line.firstIndex(of: "=") {
                let key = line[..<eq].trimmingCharacters(in: .whitespaces)
                let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if !key.isEmpty {
                    settings[key] = value
                }
            }
        }
        return XCConfigInfo(filePath: filePath, includes: includes, settings: settings)
    }

    // MARK: - SwiftPM

    public static func parsePackageSwift(_ content: String, filePath: String) -> SwiftPackageManifestInfo {
        let name = capture(#"name\s*:\s*"([^"]+)""#, in: content)
        let products = captures(#"\.(?:library|executable|plugin)\(\s*name\s*:\s*"([^"]+)""#, in: content)
        let targets = captures(#"\.(?:target|executableTarget|testTarget|macro)\(\s*name\s*:\s*"([^"]+)""#, in: content)
        let deps = captures(#"\.package\([^)]*?(?:url|path)\s*:\s*"([^"]+)""#, in: content)
        return SwiftPackageManifestInfo(
            filePath: filePath,
            name: name,
            products: products,
            targets: targets,
            dependencies: deps
        )
    }

    public static func parsePackageResolved(_ data: Data) -> [SwiftPackagePin] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }

        // Format v2 / v3: `{ "pins": [ { "identity", "location", "state": { "version", "branch", "revision" } } ] }`
        if let pins = root["pins"] as? [[String: Any]] {
            return pins.compactMap { pin in
                guard let identity = pin["identity"] as? String else { return nil }
                let location = (pin["location"] as? String) ?? ""
                let state = pin["state"] as? [String: Any] ?? [:]
                return SwiftPackagePin(
                    identity: identity,
                    location: location,
                    version: state["version"] as? String,
                    branch: state["branch"] as? String,
                    revision: state["revision"] as? String
                )
            }
        }

        // Format v1: `{ "object": { "pins": [ { "package", "repositoryURL", "state": { ... } } ] } }`
        if let object = root["object"] as? [String: Any],
           let pins = object["pins"] as? [[String: Any]] {
            return pins.compactMap { pin in
                guard let pkg = pin["package"] as? String else { return nil }
                let url = (pin["repositoryURL"] as? String) ?? ""
                let state = pin["state"] as? [String: Any] ?? [:]
                return SwiftPackagePin(
                    identity: pkg.lowercased(),
                    location: url,
                    version: state["version"] as? String,
                    branch: state["branch"] as? String,
                    revision: state["revision"] as? String
                )
            }
        }

        return []
    }

    // MARK: - CocoaPods

    public static func parsePodfile(_ content: String) -> [CocoaPodDependency] {
        var deps: [CocoaPodDependency] = []
        var currentTarget: String?

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.components(separatedBy: "#").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !line.isEmpty else { continue }
            if let target = capture(#"target\s+['"]([^'"]+)['"]"#, in: line) {
                currentTarget = target
                continue
            }
            if line == "end" {
                currentTarget = nil
                continue
            }
            if let pod = capture(#"pod\s+['"]([^'"]+)['"]"#, in: line) {
                let version = capture(#"pod\s+['"][^'"]+['"]\s*,\s*['"]([^'"]+)['"]"#, in: line)
                deps.append(CocoaPodDependency(name: pod, version: version, target: currentTarget))
            }
        }
        return deps
    }

    // MARK: - Apple Resources

    /// Asset metadata may name only a real, adjacent image inside the catalog.
    public static func assetImageURL(named name: String, beside contents: URL, root: URL) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("\0"),
              LanguageRegistry.assetImageExtensions.contains((name as NSString).pathExtension.lowercased()) else { return nil }
        let directory = contents.deletingLastPathComponent().resolvingSymlinksInPath()
        let url = directory.appendingPathComponent(name)
        guard directory.path.hasPrefix(root.resolvingSymlinksInPath().path + "/"),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return url
    }

    public static func parseAssetCatalogContents(_ data: Data, filePath: String) -> AppleAssetInfo {
        let lower = filePath.lowercased()
        let parent = (filePath as NSString).deletingLastPathComponent
        let bundleName = (parent as NSString).lastPathComponent
        let name = (bundleName as NSString).deletingPathExtension

        let kind: AppleAssetInfo.Kind
        if lower.contains(".imageset/") { kind = .imageSet }
        else if lower.contains(".colorset/") { kind = .colorSet }
        else if lower.contains(".appiconset/") { kind = .appIconSet }
        else { kind = .other }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return AppleAssetInfo(filePath: filePath, name: name, kind: kind)
        }

        let imageFiles: [String] = (root["images"] as? [[String: Any]] ?? [])
            .compactMap { $0["filename"] as? String }

        let colors: [AppleColorComponent] = (root["colors"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let color = entry["color"] as? [String: Any],
                  let comps = color["components"] as? [String: String],
                  let r = parseColorComponent(comps["red"]),
                  let g = parseColorComponent(comps["green"]),
                  let b = parseColorComponent(comps["blue"]) else {
                return nil
            }
            let a = comps["alpha"].flatMap(parseColorComponent) ?? 1.0
            return AppleColorComponent(red: r, green: g, blue: b, alpha: a)
        }

        return AppleAssetInfo(filePath: filePath, name: name, kind: kind, imageFiles: imageFiles, colors: colors)
    }

    public static func parseStringCatalog(_ data: Data) -> [LocalizationEntry] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = root["strings"] as? [String: Any] else {
            return []
        }

        return strings.keys.sorted().map { key in
            var translations: [String: String] = [:]
            if let entry = strings[key] as? [String: Any],
               let locs = entry["localizations"] as? [String: Any] {
                for (locale, value) in locs {
                    if let dict = value as? [String: Any],
                       let unit = dict["stringUnit"] as? [String: Any],
                       let text = unit["value"] as? String {
                        translations[locale] = text
                    }
                }
            }
            return LocalizationEntry(key: key, translations: translations)
        }
    }

    public static func parseLegacyStrings(_ content: String, locale: String = "base") -> [LocalizationEntry] {
        let regex = try! NSRegularExpression(pattern: #""((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)";"#)
        let ns = content as NSString
        return regex.matches(in: content, range: NSRange(location: 0, length: ns.length)).map { match in
            let key = ns.substring(with: match.range(at: 1))
            let val = ns.substring(with: match.range(at: 2))
            return LocalizationEntry(key: key, translations: [locale: val])
        }
    }

    // MARK: - Helpers

    private static func parseColorComponent(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespaces) else { return nil }
        if raw.hasPrefix("0x") || raw.hasPrefix("0X"),
           let value = UInt8(raw.dropFirst(2), radix: 16) {
            return Double(value) / 255.0
        }
        guard let value = Double(raw), value.isFinite else { return nil }
        return min(1, max(0, value))
    }

    private static func capture(_ pattern: String, in text: String, dotAll: Bool = false) -> String? {
        let options: NSRegularExpression.Options = dotAll ? [.dotMatchesLineSeparators] : []
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else {
            return nil
        }
        return ns.substring(with: match.range(at: 1))
    }

    private static func captures(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { match in
            guard match.numberOfRanges > 1 else { return nil }
            return ns.substring(with: match.range(at: 1))
        }
    }

    private static func listIDs(named field: String, in block: String) -> [String] {
        guard let body = capture("\(field)\\s*=\\s*\\((.*?)\\);", in: block, dotAll: true) else { return [] }
        return captures(#"([A-F0-9a-f]{16,24})"#, in: body)
    }
}
