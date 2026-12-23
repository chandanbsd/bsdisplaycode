import Foundation

/// Reads Gradle scripts, version catalogs and lock files. It understands the common literal forms and reports
/// what it could not follow, because evaluating a script would mean running it.
struct GradleParser {
    /// Versions fixed by `gradle.lockfile`, by directory and then module. A module can be locked more than once.
    private var locks: [String: [String: Set<String>]] = [:]
    /// `libs.` aliases with the module and version they stand for, by the directory they apply to.
    private var catalogs: [String: [String: String]] = [:]

    private static let comment = TextPattern(#"(?s)/\*.*?\*/|//[^\n]*"#)
    private static let moduleReference = TextPattern(#"(?m)^\s*(?:include\b|[\w]+[\s(]+project\s*\()([^\n]+)"#)
    private static let quotedModule = TextPattern(#"['"]:?([\w:.-]+)['"]"#)
    private static let detail = TextPattern(
        #"(?m)^\s*((?:rootProject\.name|sourceSets\b|sourceCompatibility|languageVersion|configurations\b|[\w.]+\.srcDir)[^\n]*)"#
    )
    private static let javaVersion = TextPattern(#"JavaLanguageVersion\.of\((\d+)"#)
    private static let literalDependency = TextPattern(#"(?m)^\s*(\w+)\s*[( ]\s*['"]([^'"\s]+:[^'"\s]+)['"]"#)
    private static let catalogDependency = TextPattern(#"(?m)^\s*(\w+)\s*[( ]\s*libs\.([\w.]+)"#)

    init(_ manifests: [String: String]) {
        for (path, text) in manifests {
            let directory = (path as NSString).deletingLastPathComponent
            if path.hasSuffix(".lockfile") {
                locks[directory] = Self.lockedVersions(text)
            } else if path.hasSuffix("libs.versions.toml") {
                // A catalog in `gradle/` belongs to the build that holds the folder.
                let isInGradleFolder = (directory as NSString).lastPathComponent == "gradle"
                catalogs[isInGradleFolder ? (directory as NSString).deletingLastPathComponent : directory] = Self.aliases(text)
            }
        }
    }

    /// The project a script or lock file describes, or `nil` for files that only support others.
    func parse(_ text: String, path: String) -> JavaProject? {
        var project = JavaProject(path: path)
        if path.hasSuffix(".lockfile") {
            for module in (locks[project.directory] ?? [:]).keys.sorted() {
                add(module, requested: nil, configuration: "Locked", to: &project)
            }
            return project
        }
        guard ["build.gradle", "settings.gradle"].contains(where: project.fileName.hasPrefix) else { return nil }

        let script = Self.comment.removingMatches(in: text)
        project.modules = Self.moduleReference.captures(in: script).flatMap(Self.quotedModule.captures)
        project.details = Self.detail.captures(in: script)
        project.javaVersions = Set(Self.javaVersion.captures(in: script).compactMap(Int.init))
        for entry in Self.literalDependency.captureGroups(in: script) {
            addCoordinates(entry[1], configuration: entry[0], to: &project)
        }
        let catalog = catalog(for: project.directory)
        for entry in Self.catalogDependency.captureGroups(in: script) {
            if let coordinates = catalog[entry[1]] {
                addCoordinates(coordinates, configuration: entry[0], to: &project)
            } else {
                project.details.append("Unresolved catalog alias \(entry[1])")
            }
        }
        project.details.append("Static declarations only. Plugins and dynamic settings are unevaluated.")
        return project
    }

    /// Adds `group:artifact` or `group:artifact:version`.
    private func addCoordinates(_ coordinates: String, configuration: String, to project: inout JavaProject) {
        let parts = coordinates.components(separatedBy: ":")
        guard (2...3).contains(parts.count) else { return }
        add(parts.prefix(2).joined(separator: ":"), requested: parts.count == 3 ? parts[2] : nil,
            configuration: configuration, to: &project)
    }

    private func add(_ module: String, requested: String?, configuration: String, to project: inout JavaProject) {
        let locked = locks[project.directory]?[module] ?? []
        if locked.count > 1 { project.details.append("Conflicting locks for \(module)") }
        let version = locked.isEmpty ? requested : locked.count == 1 ? locked.first : nil
        project.dependencies.append(JavaDependency(module: module, version: version, configuration: configuration))
    }

    private func catalog(for directory: String) -> [String: String] {
        let owner = catalogs.keys
            .filter { $0.isEmpty || directory == $0 || directory.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        return owner.flatMap { catalogs[$0] } ?? [:]
    }

    /// Lines such as `org.demo:core:2.1=runtimeClasspath`.
    private static func lockedVersions(_ text: String) -> [String: Set<String>] {
        var versions: [String: Set<String>] = [:]
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.prefix { $0 != "=" }.split(separator: ":").map(String.init)
            guard parts.count == 3 else { continue }
            versions["\(parts[0]):\(parts[1])", default: []].insert(parts[2])
        }
        return versions
    }

    /// The `[libraries]` of a version catalog, named as scripts write them: `demo-core` is used as `demo.core`.
    private static func aliases(_ text: String) -> [String: String] {
        let catalog = TOMLDocument.parse(text)
        let versions = catalog["versions"]
        var aliases: [String: String] = [:]
        for (alias, library) in catalog["libraries"]?.tableValue ?? [:] {
            let coordinates: String
            if let shorthand = library.stringValue {
                coordinates = shorthand
            } else {
                let pair = [library["group"]?.stringValue, library["name"]?.stringValue].compactMap { $0 }
                guard let module = library["module"]?.stringValue ?? (pair.count == 2 ? pair.joined(separator: ":") : nil)
                else { continue }
                let version = library[path: "version", "ref"]?.stringValue.flatMap { versions?[$0]?.stringValue }
                    ?? library["version"]?.stringValue
                coordinates = [module, version].compactMap { $0 }.joined(separator: ":")
            }
            aliases[alias.replacingOccurrences(of: "-", with: ".").replacingOccurrences(of: "_", with: ".")] = coordinates
        }
        return aliases
    }
}
