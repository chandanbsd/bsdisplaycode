import Foundation

public struct JavaDependency: Hashable, Sendable {
    public let module: String
    public let version: String?
    public let configuration: String

    public var sourceURL: URL? {
        let parts = module.components(separatedBy: ":")
        guard parts.count == 2, let version, !version.uppercased().contains("SNAPSHOT"),
              !["LATEST", "RELEASE"].contains(version.uppercased()),
              (parts + [version]).allSatisfy({ value in
                  value.range(of: #"^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$"#, options: .regularExpression) != nil
                      && !value.contains("..")
              }) else { return nil }
        let group = parts[0].replacingOccurrences(of: ".", with: "/")
        return URL(string: "https://repo.maven.apache.org/maven2/\(group)/\(parts[1])/\(version)/\(parts[1])-\(version)-sources.jar")
    }
}

public struct JavaProject: Sendable, Identifiable {
    public let id: String
    public var name: String
    public var details: [String] = []
    public var dependencies: [JavaDependency] = []
    public var modules: [String] = []

    public static func parse(_ manifests: [String: String]) -> [JavaProject] {
        var projects: [JavaProject] = []
        var catalogs: [String: [String: String]] = [:]
        var locks: [String: [String: Set<String>]] = [:]
        for (path, text) in manifests {
            let dir = (path as NSString).deletingLastPathComponent
            if path.hasSuffix(".lockfile") {
                for line in text.split(separator: "\n") where !line.hasPrefix("#") {
                    let parts = line.prefix { $0 != "=" }.split(separator: ":")
                    if parts.count == 3 {
                        locks[dir, default: [:]][parts.prefix(2).joined(separator: ":"), default: []].insert(String(parts[2]))
                    }
                }
            }
            if path.hasSuffix("libs.versions.toml") {
                let root = (dir as NSString).lastPathComponent == "gradle" ? (dir as NSString).deletingLastPathComponent : dir
                var versions: [String: String] = [:]
                for row in captures(#"(?m)^\s*([\w.-]+)\s*=\s*"([^"]+)""#, text) { versions[row[0]] = row[1] }
                for row in captures(#"(?m)^\s*([\w.-]+)\s*=\s*\{([^}\n]+)\}"#, text) {
                    let body = row[1]
                    guard let module = captures(#"module\s*=\s*"([^"]+)""#, body).first?.first else { continue }
                    let ref = captures(#"version\.ref\s*=\s*"([^"]+)""#, body).first?.first
                    let version = ref.flatMap { versions[$0] } ?? captures(#"version\s*=\s*"([^"]+)""#, body).first?.first
                    catalogs[root, default: [:]][row[0].replacingOccurrences(of: "-", with: ".")] = module + ":" + (version ?? "?")
                }
            }
        }
        for path in manifests.keys.sorted() {
            guard let text = manifests[path] else { continue }
            let file = (path as NSString).lastPathComponent
            let dir = (path as NSString).deletingLastPathComponent
            if file == "pom.xml" {
                projects.append(Pom().read(text, path: path))
                continue
            }
            guard file.hasPrefix("build.gradle") || file.hasPrefix("settings.gradle") || file.hasSuffix(".lockfile") else { continue }
            var project = JavaProject(id: path, name: path)
            let clean = text.replacingOccurrences(of: #"(?s)/\*.*?\*/|//[^\n]*"#, with: "", options: .regularExpression)
            for row in captures(#"(?m)^\s*(?:include\b|[\w]+[\s(]+project\s*\()([^\n]+)"#, clean) {
                project.modules += captures(#"['"]:?([\w:.-]+)['"]"#, row[0]).map { $0[0] }
            }
            project.details = captures(#"(?m)^\s*((?:rootProject\.name|sourceSets\b|sourceCompatibility|languageVersion|configurations\b|[\w.]+\.srcDir)[^\n]*)"#, clean).map { $0[0] }
            let catalog = catalogs.keys.filter { $0.isEmpty || dir == $0 || dir.hasPrefix($0 + "/") }.max { $0.count < $1.count }
            var entries = captures(#"(?m)^\s*(\w+)\s*[( ]\s*['"]([^'"\s]+:[^'"\s]+)['"]"#, clean)
            for row in captures(#"(?m)^\s*(\w+)\s*[( ]\s*libs\.([\w.]+)"#, clean) {
                if let catalog, let value = catalogs[catalog]?[row[1]] { entries.append([row[0], value]) }
                else { project.details.append("Unresolved catalog alias " + row[1]) }
            }
            if file.hasSuffix(".lockfile") {
                entries = (locks[dir] ?? [:]).keys.sorted().map { ["Locked", $0] }
            } else {
                project.details.append("Static declarations only. Plugins and dynamic settings are unevaluated.")
            }
            for row in entries {
                let parts = row[1].components(separatedBy: ":")
                guard (2...3).contains(parts.count) else { continue }
                let module = parts.prefix(2).joined(separator: ":")
                let versions = locks[dir]?[module] ?? []
                let requested = parts.count == 3 && parts[2] != "?" ? parts[2] : nil
                let version = versions.isEmpty ? requested : versions.count == 1 ? versions.first : nil
                if versions.count > 1 { project.details.append("Conflicting locks for " + module) }
                project.dependencies.append(JavaDependency(module: module, version: version, configuration: row[0]))
            }
            projects.append(project)
        }
        return projects
    }

    static func captures(_ pattern: String, _ text: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let string = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: string.length)).map { match in
            (1..<match.numberOfRanges).map { string.substring(with: match.range(at: $0)) }
        }
    }
}

private final class Pom: NSObject, XMLParserDelegate {
    var stack: [String] = []
    var fields: [String: String] = [:], dependency: [String: String] = [:]
    var entries: [[String: String]] = []
    var modules: [String] = [], details: [String] = []
    var value = ""

    func read(_ text: String, path: String) -> JavaProject {
        var project = JavaProject(id: path, name: path)
        let parser = XMLParser(data: Data(text.utf8))
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard !text.contains("<!DOCTYPE"), parser.parse() else {
            project.details = ["Unsupported or invalid POM"]
            return project
        }
        func expand(_ input: String?) -> String? {
            guard let input else { return nil }
            if input.hasPrefix("$"+"{"), input.hasSuffix("}") {
                return fields["project.properties." + input.dropFirst(2).dropLast()] ?? fields[String(input.dropFirst(2).dropLast())]
            }
            return input
        }
        project.name = fields["project.artifactId"] ?? path
        project.modules = modules
        project.details = details
        if let parent = fields["project.parent.artifactId"] {
            project.details.append("Parent " + parent + " " + (fields["project.parent.version"] ?? "unverified"))
        }
        var managed: [String: String] = [:]
        for entry in entries where entry["managed"] != nil {
            if let key = entry["key"] { managed[key] = expand(entry["version"]) }
        }
        for entry in entries {
            guard let key = entry["key"] else { continue }
            let version = entry["version"] == nil ? managed[key] : expand(entry["version"])
            project.dependencies.append(JavaDependency(module: key, version: version,
                configuration: entry["managed"] ?? entry["profile"] ?? entry["scope"] ?? "compile"))
        }
        return project
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        stack.append(name)
        value = ""
        if name == "dependency" { dependency = [:] }
        if stack.count > 128 { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { value += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let key = stack.joined(separator: ".")
        stack.removeLast()
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { fields[key] = text }
        if stack.last == "dependency" { dependency[name] = text }
        if name == "dependency", !stack.contains("plugin"), let group = dependency["groupId"], let artifact = dependency["artifactId"] {
            dependency["key"] = group + ":" + artifact
            if stack.contains("dependencyManagement") { dependency["managed"] = "Managed" }
            if stack.contains("profile") { dependency["profile"] = "Conditional profile" }
            entries.append(dependency)
        }
        if name == "module" && stack.last == "modules" { modules.append(text) }
        if key == "project.profiles.profile.id" { details.append("Profile " + text) }
        if ["java.version", "sourceDirectory", "testSourceDirectory", "mainClass"].contains(name) { details.append(name + " " + text) }
        value = ""
    }
}

/// Restrict cross-module navigation to declared edges and the archives belonging to that module.
struct JavaVisibility {
    var roots = Set<String>()
    var edges: [String: Set<String>] = [:]
    var archives: [String: Set<String>] = [:]

    init(_ projects: [JavaProject], sources: [String: String]) {
        let builds = projects.filter { $0.id.hasSuffix("pom.xml") || ($0.id as NSString).lastPathComponent.hasPrefix("build.gradle") }
        for build in builds {
            let root = (build.id as NSString).deletingLastPathComponent
            roots.insert(root)
            for module in build.modules {
                edges[root, default: []].insert(module.replacingOccurrences(of: ":", with: "/"))
            }
            for dep in build.dependencies where !["Managed", "Conditional profile"].contains(dep.configuration) {
                for other in builds where dep.module.hasSuffix(":" + other.name) {
                    edges[root, default: []].insert((other.id as NSString).deletingLastPathComponent)
                }
                if let url = dep.sourceURL, let dir = sources[url.absoluteString] {
                    archives[root, default: []].insert(dir + "/")
                }
            }
        }
    }

    func root(_ path: String) -> String? {
        roots.filter { $0.isEmpty || path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    func allows(_ path: String, from source: String) -> Bool {
        guard !source.hasPrefix("/"), let origin = root(source) else { return true }
        let destination = root(path)
        var queue = [origin], seen: Set<String> = []
        while let current = queue.popLast() {
            guard seen.insert(current).inserted else { continue }
            if path.hasPrefix("/") {
                if archives[current]?.contains(where: { path.hasPrefix($0) }) == true { return true }
            } else if current == destination { return true }
            queue += edges[current] ?? []
        }
        return false
    }
}

public extension JavaProject {
    static func jdkDocumentation(symbol: String, imports: [String], projects: [JavaProject]) -> ExternalSymbolFallback? {
        let explicit = imports.filter { $0.hasPrefix("java.") && $0.hasSuffix("." + symbol) }
        let implicit = ["String", "System", "Object", "Integer", "Boolean", "Double", "Class", "Throwable", "Exception", "Math", "Thread"]
        guard let type = explicit.first ?? (implicit.contains(symbol) ? "java.lang." + symbol : nil) else { return nil }
        let versions = Set(projects.flatMap(\.details).flatMap {
            captures(#"(?:java\.version\s+|JavaLanguageVersion\.of\()(\d+)"#, $0).compactMap { Int($0[0]) }
        })
        guard versions.count == 1, let version = versions.first, version >= 11 else {
            return ExternalSymbolFallback(symbolName: symbol, reason: "The JDK version is unverified. No matching local declaration was found.")
        }
        let module: String
        switch type {
        case let t where t.hasPrefix("java.sql."): module = "java.sql"
        case let t where t.hasPrefix("java.net.http."): module = "java.net.http"
        case let t where ["java.lang.", "java.util.", "java.io.", "java.time.", "java.math.", "java.nio.", "java.net."].contains(where: t.hasPrefix):
            module = "java.base"
        default: return nil
        }
        let path = type.replacingOccurrences(of: ".", with: "/")
        guard let url = URL(string: "https://docs.oracle.com/en/java/javase/\(version)/docs/api/\(module)/\(path).html") else { return nil }
        return ExternalSymbolFallback(symbolName: symbol,
            reason: "Local JDK source unavailable. Documentation uses the declared Java \(version) target. The installed toolchain is unverified.",
            documentationLinks: [DocumentationLink(title: type, moduleName: module, url: url)])
    }
}
