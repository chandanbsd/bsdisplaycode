import Foundation

/// Pure-data parsers for Xcode projects, workspaces, schemes, xcconfigs, SwiftPM, CocoaPods,
/// asset catalogs, and localization files. Never executes manifests, hooks, or build scripts.
public enum AppleProjectParsers {
    // MARK: - Xcode .pbxproj

    /// One entry of the project file's `objects`: a 24-digit identifier and the text between its braces.
    private struct ProjectObject {
        let id: String
        let body: String

        private static let type = field("isa")
        private static let nameField = field("name")

        var type: String? { Self.type.firstCapture(in: body) }
        var name: String? { Self.nameField.firstCapture(in: body) }

        /// Matches `name = value;` with or without quotes.
        static func field(_ name: String) -> TextPattern {
            TextPattern("\\b\(name)\\s*=\\s*\"?([^\";]+)\"?;")
        }

        /// Matches the text of `name = ( ... );`.
        static func list(_ name: String) -> TextPattern {
            TextPattern("\\b\(name)\\s*=\\s*\\((.*?)\\);", options: .dotMatchesLineSeparators)
        }

        func identifiers(in list: TextPattern) -> [String] {
            list.firstCapture(in: body).map(AppleProjectParsers.objectID.captures) ?? []
        }
    }

    private static let objectID = TextPattern("([A-F0-9a-f]{16,24})")
    private static let projectObject = TextPattern(
        #"([A-F0-9a-f]{16,24})\s*(?:/\*.*?\*/\s*)?=\s*\{(.*?)\n\t\t\};"#, options: .dotMatchesLineSeparators
    )
    private static let productName = ProjectObject.field("productName")
    private static let productType = ProjectObject.field("productType")
    private static let dependencyTarget = TextPattern(#"\btarget\s*=\s*([A-F0-9a-f]{16,24})"#)
    private static let dependencies = ProjectObject.list("dependencies")
    private static let packageProducts = ProjectObject.list("packageProductDependencies")
    private static let buildSettings = TextPattern(#"buildSettings\s*=\s*\{(.*?)\};"#, options: .dotMatchesLineSeparators)
    private static let buildSetting = TextPattern(#"([A-Za-z0-9_]+)\s*=\s*"?([^";\n]+)"?;"#)

    public static func parsePBXProj(_ content: String, filePath: String) -> XcodeProjectInfo {
        let objects = projectObject.captureGroups(in: content).map { ProjectObject(id: $0[0], body: $0[1]) }
            .sorted { $0.id < $1.id }

        // Targets refer to these by identifier, so their names are collected first.
        var names: [String: String] = [:]
        for object in objects {
            switch object.type {
            case "XCSwiftPackageProductDependency": names[object.id] = productName.firstCapture(in: object.body)
            case "PBXTargetDependency": names[object.id] = object.name ?? dependencyTarget.firstCapture(in: object.body)
            default: break
            }
        }

        let targets = objects.filter { $0.type == "PBXNativeTarget" }.map { object in
            let productType = productType.firstCapture(in: object.body) ?? ""
            return AppleTargetInfo(
                id: object.id, name: object.name ?? object.id, productType: productType, role: targetRole(for: productType),
                dependencies: object.identifiers(in: dependencies).map { names[$0] ?? $0 },
                packageProducts: object.identifiers(in: packageProducts).map { names[$0] ?? $0 }
            )
        }
        let configurations = objects.filter { $0.type == "XCBuildConfiguration" }.map { object in
            let settings = buildSettings.firstCapture(in: object.body).map(buildSetting.captureGroups) ?? []
            return XcodeBuildConfigurationInfo(
                id: object.id, name: object.name ?? object.id,
                settings: Dictionary(
                    settings.map { ($0[0], $0[1].trimmingCharacters(in: .whitespaces)) }, uniquingKeysWith: { $1 }
                )
            )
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

    // MARK: - Patterns

    private static let workspaceLocation = TextPattern(#"location\s*=\s*"(?:group|self|absolute):([^"]+)""#)
    private static let configInclude = TextPattern(#"#include\??\s+"([^"]+)""#)
    private static let packageName = TextPattern(#"name\s*:\s*"([^"]+)""#)
    private static let packageProduct = TextPattern(#"\.(?:library|executable|plugin)\(\s*name\s*:\s*"([^"]+)""#)
    private static let packageTarget = TextPattern(#"\.(?:target|executableTarget|testTarget|macro)\(\s*name\s*:\s*"([^"]+)""#)
    private static let packageDependency = TextPattern(#"\.package\([^)]*?(?:url|path)\s*:\s*"([^"]+)""#)
    private static let podTarget = TextPattern(#"target\s+['"]([^'"]+)['"]"#)
    private static let podName = TextPattern(#"pod\s+['"]([^'"]+)['"]"#)
    private static let podVersion = TextPattern(#"pod\s+['"][^'"]+['"]\s*,\s*['"]([^'"]+)['"]"#)

    // MARK: - .xcworkspacedata & .xcscheme

    public static func parseWorkspaceData(_ xml: String) -> [String] {
        workspaceLocation.captures(in: xml)
    }

    public static func parseSchemeName(fromPath path: String) -> String {
        let file = (path as NSString).lastPathComponent
        return (file as NSString).deletingPathExtension
    }

    // MARK: - .xcconfig

    public static func parseXCConfig(_ content: String, filePath: String) -> XCConfigInfo {
        var includes: [String] = []
        var settings: [String: String] = [:]

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.components(separatedBy: "//").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard !line.isEmpty else { continue }
            if line.hasPrefix("#include"),
               let path = configInclude.firstCapture(in: line) {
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
        let name = packageName.firstCapture(in: content)
        let products = packageProduct.captures(in: content)
        let targets = packageTarget.captures(in: content)
        let deps = packageDependency.captures(in: content)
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
            if let target = podTarget.firstCapture(in: line) {
                currentTarget = target
                continue
            }
            if line == "end" {
                currentTarget = nil
                continue
            }
            if let pod = podName.firstCapture(in: line) {
                let version = podVersion.firstCapture(in: line)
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

    private static let localizedString = TextPattern(#""((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)";"#)

    public static func parseLegacyStrings(_ content: String, locale: String = "base") -> [LocalizationEntry] {
        localizedString.captureGroups(in: content).map {
            LocalizationEntry(key: $0[0], translations: [locale: $0[1]])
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
}
