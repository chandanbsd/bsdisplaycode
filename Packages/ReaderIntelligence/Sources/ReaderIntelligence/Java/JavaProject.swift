import Foundation

/// One published version of a library on Maven Central. Ranges, snapshots and anything that is not a plain
/// coordinate have no release, so a source archive is never guessed.
public struct JavaRelease: Hashable, Sendable {
    public let group: String
    public let artifact: String
    public let version: String

    private static let component = TextPattern(#"^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$"#)
    private static let movingVersions: Set<String> = ["LATEST", "RELEASE"]

    init?(module: String, version: String) {
        let parts = module.components(separatedBy: ":")
        guard parts.count == 2, !version.uppercased().contains("SNAPSHOT"),
              !Self.movingVersions.contains(version.uppercased()),
              (parts + [version]).allSatisfy({ Self.component.matches($0) && !$0.contains("..") }) else { return nil }
        group = parts[0]
        artifact = parts[1]
        self.version = version
    }

    public var module: String { "\(group):\(artifact)" }

    public var sourceURL: URL {
        let folder = group.replacingOccurrences(of: ".", with: "/")
        return URL(string: "https://repo.maven.apache.org/maven2")!
            .appending(path: "\(folder)/\(artifact)/\(version)/\(artifact)-\(version)-sources.jar")
    }
}

public struct JavaDependency: Hashable, Sendable {
    public enum Role: Hashable, Sendable {
        /// Used by the build that names it.
        case declared
        /// Only fixes a version for builds that use the library.
        case managed
        /// Applies when a Maven profile is active, which a reader cannot know.
        case conditional
    }

    /// `group:artifact`.
    public let module: String
    public let version: String?
    /// The Maven scope or Gradle configuration, as written.
    public let configuration: String
    public let role: Role

    public init(module: String, version: String?, configuration: String, role: Role = .declared) {
        self.module = module
        self.version = version
        self.configuration = configuration
        self.role = role
    }

    public var release: JavaRelease? {
        version.flatMap { JavaRelease(module: module, version: $0) }
    }

    var isActive: Bool { role == .declared }
    var isTestOnly: Bool { configuration.lowercased().hasPrefix("test") }

    func withVersion(_ version: String?) -> JavaDependency {
        JavaDependency(module: module, version: version, configuration: configuration, role: role)
    }
}

/// A Maven or Gradle manifest, read as text. Plugins and dynamic settings are never evaluated.
public struct JavaProject: Sendable, Identifiable {
    /// The manifest's path in the workspace.
    public let id: String
    public var name: String
    /// Facts worth showing as they are, one per line.
    public var details: [String] = []
    public var dependencies: [JavaDependency] = []
    public var modules: [String] = []
    /// The Java versions the manifest targets.
    var javaVersions: Set<Int> = []
    /// `group:artifact` and version of the project itself, when Maven states them.
    var coordinate: String?
    var release: String?
    /// Versions this project fixes for itself and the projects that inherit from it, by module.
    var managedVersions: [String: String] = [:]
    /// `group:artifact:version` of the Maven parent.
    var parent: String?

    init(path: String) {
        id = path
        name = path
    }

    var fileName: String { (id as NSString).lastPathComponent }
    var directory: String { (id as NSString).deletingLastPathComponent }
    var isMaven: Bool { fileName == "pom.xml" }
    /// Whether the manifest describes a module, and not settings or a lock file.
    var isBuild: Bool { isMaven || fileName.hasPrefix("build.gradle") }

    /// - Parameter manifests: The text of each Maven and Gradle file, by path.
    public static func parse(_ manifests: [String: String]) -> [JavaProject] {
        let gradle = GradleParser(manifests)
        let projects = manifests.sorted { $0.key < $1.key }.compactMap { path, text in
            (path as NSString).lastPathComponent == "pom.xml"
                ? MavenPomParser.parse(text, path: path) : gradle.parse(text, path: path)
        }
        return resolvingInheritedVersions(projects)
    }

    /// Fills in versions from checked-in Maven parents. A parent counts only when its complete coordinates match
    /// and exactly one project has them.
    private static func resolvingInheritedVersions(_ projects: [JavaProject]) -> [JavaProject] {
        let byCoordinate = Dictionary(grouping: projects.filter { $0.coordinate != nil && $0.release != nil }) {
            "\($0.coordinate ?? ""):\($0.release ?? "")"
        }
        return projects.map { project in
            var versions = project.managedVersions
            var visited: Set<String> = []
            var next = project.parent
            while let key = next, visited.insert(key).inserted, let matches = byCoordinate[key], matches.count == 1 {
                versions.merge(matches[0].managedVersions) { own, _ in own }
                next = matches[0].parent
            }
            var project = project
            project.dependencies = project.dependencies.map { dependency in
                dependency.version == nil ? dependency.withVersion(versions[dependency.module]) : dependency
            }
            return project
        }
    }
}
