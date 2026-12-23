import Foundation

/// Reads one `pom.xml`. External entities are never loaded, and a file with a document type is refused.
final class MavenPomParser: NSObject {
    static func parse(_ text: String, path: String) -> JavaProject {
        var project = JavaProject(path: path)
        let parser = XMLParser(data: Data(text.utf8))
        parser.shouldResolveExternalEntities = false
        let pom = MavenPomParser()
        parser.delegate = pom
        guard !text.contains("<!DOCTYPE"), parser.parse() else {
            project.details = ["Unsupported or invalid POM"]
            return project
        }
        pom.fill(&project)
        return project
    }

    /// A `<dependency>` as written, before properties and managed versions are applied.
    private struct Entry {
        var fields: [String: String] = [:]
        var role = JavaDependency.Role.declared

        var module: String? {
            guard let group = fields["groupId"], let artifact = fields["artifactId"] else { return nil }
            return "\(group):\(artifact)"
        }
    }

    private static let maxDepth = 128
    private static let detailElements: Set<String> = ["java.version", "sourceDirectory", "testSourceDirectory", "mainClass"]

    /// The open elements, outermost first.
    private var elements: [String] = []
    private var text = ""
    /// The last text of each element, by its dotted path from the root.
    private var values: [String: String] = [:]
    private var entry = Entry()
    private var entries: [Entry] = []
    private var modules: [String] = []
    private var details: [String] = []

    private func fill(_ project: inout JavaProject) {
        let parentVersion = values["project.parent.version"]
        project.name = values["project.artifactId"] ?? project.id
        project.coordinate = (values["project.groupId"] ?? values["project.parent.groupId"]).map { "\($0):\(project.name)" }
        project.release = expand(values["project.version"] ?? parentVersion)
        project.modules = modules
        project.details = details
        project.javaVersions = Set(["java.version", "maven.compiler.release"].compactMap { property in
            expand(values["project.properties.\(property)"]).flatMap(Int.init)
        })
        if let artifact = values["project.parent.artifactId"] {
            project.details.append("Parent \(artifact) \(parentVersion ?? "unverified")")
            if let group = values["project.parent.groupId"], let parentVersion {
                project.parent = "\(group):\(artifact):\(parentVersion)"
            }
        }
        for entry in entries where entry.role == .managed {
            if let module = entry.module { project.managedVersions[module] = expand(entry.fields["version"]) }
        }
        project.dependencies = entries.compactMap { entry in
            guard let module = entry.module else { return nil }
            let written = entry.fields["version"]
            return JavaDependency(
                module: module, version: written.map { expand($0) ?? $0 } ?? project.managedVersions[module],
                configuration: label(for: entry), role: entry.role
            )
        }
    }

    private func label(for entry: Entry) -> String {
        switch entry.role {
        case .managed: "Managed"
        case .conditional: "Conditional profile"
        case .declared: entry.fields["scope"] ?? "compile"
        }
    }

    /// Replaces a value that is one `${property}`, or returns `nil` when the property is not in this file.
    private func expand(_ value: String?) -> String? {
        guard let value, value.hasPrefix("${"), value.hasSuffix("}") else { return value }
        let property = value.dropFirst(2).dropLast()
        return values["project.properties.\(property)"] ?? values[String(property)]
    }
}

extension MavenPomParser: XMLParserDelegate {
    func parser(
        _ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
        attributes: [String: String]
    ) {
        elements.append(name)
        text = ""
        if name == "dependency" { entry = Entry() }
        if elements.count > Self.maxDepth { parser.abortParsing() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let path = elements.joined(separator: ".")
        elements.removeLast()
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        if !value.isEmpty { values[path] = value }
        if elements.last == "dependency" { entry.fields[name] = value }
        if name == "dependency", !elements.contains("plugin") { finishDependency() }
        if name == "module", elements.last == "modules" { modules.append(value) }
        if path == "project.profiles.profile.id" { details.append("Profile \(value)") }
        if Self.detailElements.contains(name) { details.append("\(name) \(value)") }
    }

    private func finishDependency() {
        if elements.contains("profile") {
            entry.role = .conditional
        } else if elements.contains("dependencyManagement") {
            entry.role = .managed
        }
        entries.append(entry)
    }
}
