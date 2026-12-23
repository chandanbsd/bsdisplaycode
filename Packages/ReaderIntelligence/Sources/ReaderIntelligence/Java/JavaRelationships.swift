import Foundation

/// Something an annotation connects, such as an endpoint, an injection or a column.
public struct JavaRelationship: Identifiable, Sendable {
    public let label: String
    /// The annotated declaration.
    public let origin: NavigationTarget
    /// What it may lead to. The container decides at run time, so these are never claimed as certain.
    public let candidates: [NavigationTarget]

    public var id: String { "\(origin.id):\(label)" }
}

/// Finds Spring, Jakarta EE and Hibernate relationships from indexed annotations alone. No container is started
/// and nothing is loaded.
struct JavaRelationships {
    /// - Parameter schemas: The text of the workspace's SQL files, by path.
    static func find(in files: [FileIndexSnapshot], schemas: [String: String] = [:]) -> [JavaRelationship] {
        let finder = JavaRelationships(files: files, schemas: schemas)
        return finder.annotated.flatMap(finder.relationships).sorted { $0.label < $1.label }
    }

    /// The frameworks a project uses, judged from its imports.
    static func frameworks(importedBy imports: Set<String>) -> [String] {
        [("org.springframework.", "Spring"), ("jakarta.", "Jakarta EE"), ("org.hibernate.", "Hibernate")]
            .filter { prefix, _ in imports.contains { $0.hasPrefix(prefix) } }.map(\.1)
    }

    private struct Annotated {
        let declaration: SymbolDeclaration
        let annotations: [String: String]
        /// The written type of a field, or a method's return type.
        let type: String?

        func has(_ name: String) -> Bool { annotations[name] != nil }
        func hasAny(_ names: [String]) -> Bool { names.contains(where: has) }

        /// A string argument of an annotation: `value` stands for the unnamed one.
        func string(_ annotation: String, _ argument: String = "value") -> String? {
            annotations[annotation].flatMap { JavaRelationships.stringArgument(argument, in: $0) }
        }
    }

    private static let identifier = TextPattern(#"[A-Za-z_][A-Za-z_0-9]*"#)
    private static let httpMethods = ["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"]
    private static let componentAnnotations = [
        "Service", "Component", "Repository", "Named", "ApplicationScoped", "RequestScoped", "Singleton", "Bean",
    ]
    private static let associations = ["OneToOne", "OneToMany", "ManyToOne", "ManyToMany"]

    private let annotated: [Annotated]
    /// Annotations on each type, by file and qualified name.
    private let annotationsByOwner: [String: Annotated]
    private let fieldsByOwner: [String: [SymbolDeclaration]]
    /// Where each word of the SQL files is, in lowercase.
    private let schemaWords: [String: [NavigationTarget]]

    private init(files: [FileIndexSnapshot], schemas: [String: String]) {
        var annotated: [Annotated] = []
        var fieldsByOwner: [String: [SymbolDeclaration]] = [:]
        for file in files {
            guard let facts = file.java else { continue }
            for declaration in file.declarations {
                if let owner = declaration.enclosingSymbol, declaration.kind == .property {
                    fieldsByOwner[owner, default: []].append(declaration)
                }
                let offset = declaration.range.offset
                if let annotations = facts.annotations[offset] {
                    annotated.append(Annotated(
                        declaration: declaration, annotations: annotations, type: facts.types[offset]
                    ))
                }
            }
        }
        self.annotated = annotated
        self.fieldsByOwner = fieldsByOwner
        annotationsByOwner = Dictionary(
            annotated.map { (Self.ownerKey($0.declaration.filePath, $0.declaration.qualifiedName), $0) },
            uniquingKeysWith: { _, last in last }
        )
        schemaWords = Self.words(in: schemas)
    }

    private static func ownerKey(_ path: String, _ name: String) -> String { "\(path):\(name)" }

    private static func words(in schemas: [String: String]) -> [String: [NavigationTarget]] {
        var words: [String: [NavigationTarget]] = [:]
        for (path, sql) in schemas {
            var lineOffset = 0
            for (index, line) in sql.components(separatedBy: "\n").enumerated() {
                let text = line as NSString
                for match in identifier.matches(in: line) {
                    let word = text.substring(with: match.range)
                    words[word.lowercased(), default: []].append(NavigationTarget(
                        title: word, subtitle: "\(path):\(index + 1)", filePath: path,
                        offset: lineOffset + match.range.location, line: index + 1, symbolKind: .resource,
                        destinationKind: .resource
                    ))
                }
                lineOffset += text.length + 1
            }
        }
        return words
    }

    /// Reads `name="orders"` or a lone `"orders"` out of an annotation's arguments.
    private static func stringArgument(_ name: String, in arguments: String) -> String? {
        for part in arguments.components(separatedBy: ",") {
            let value = part.hasPrefix("\(name)=") ? part.dropFirst(name.count + 1) : part[...]
            guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else { continue }
            let text = value.dropFirst().dropLast()
            if !text.contains("\"") { return String(text) }
        }
        return nil
    }

    // MARK: - Relationships

    private func relationships(of item: Annotated) -> [JavaRelationship] {
        [endpoint(item), injection(item), table(item)].compactMap { $0 } + columns(item) + associations(item)
    }

    private func relationship(
        _ label: String, from item: Annotated, to declarations: [SymbolDeclaration] = [], schemaWord: String? = nil
    ) -> JavaRelationship {
        JavaRelationship(
            label: label, origin: NavigationTarget(declaration: item.declaration),
            candidates: declarations.map { NavigationTarget(declaration: $0) }
                + (schemaWord.flatMap { schemaWords[$0.lowercased()] } ?? [])
        )
    }

    private func endpoint(_ item: Annotated) -> JavaRelationship? {
        guard item.declaration.kind == .method else { return nil }
        let springMethod = Self.httpMethods.first { item.has("\($0.capitalized)Mapping") }
        let jakartaMethod = Self.httpMethods.first(where: item.has)
        guard springMethod != nil || jakartaMethod != nil || item.has("RequestMapping") else { return nil }

        let mapping = springMethod.flatMap { item.annotations["\($0.capitalized)Mapping"] }
            ?? item.annotations["RequestMapping"] ?? item.annotations["Path"]
        let method = springMethod ?? jakartaMethod
            ?? Self.httpMethods.first { mapping?.contains("RequestMethod.\($0)") == true } ?? "ANY"
        let owner = annotationsByOwner[Self.ownerKey(item.declaration.filePath, item.declaration.enclosingSymbol ?? "")]
        guard let prefix = Self.route(owner?.annotations["RequestMapping"] ?? owner?.annotations["Path"]),
              let suffix = Self.route(mapping) else {
            return relationship("\(method) · Computed path unavailable", from: item)
        }
        let path = [prefix, suffix].flatMap { $0.split(separator: "/") }.joined(separator: "/")
        return relationship("\(method) /\(path)", from: item)
    }

    /// The path in a mapping's arguments: empty when it names none, and `nil` when it is computed.
    private static func route(_ arguments: String?) -> String? {
        guard let arguments, !arguments.isEmpty else { return "" }
        return stringArgument("value", in: arguments) ?? stringArgument("path", in: arguments)
            ?? (arguments.hasPrefix("method=") ? "" : nil)
    }

    private func injection(_ item: Annotated) -> JavaRelationship? {
        guard item.hasAny(["Autowired", "Inject", "Resource"]) else { return nil }
        let type = item.type ?? item.declaration.name
        let qualifier = item.string("Qualifier") ?? item.string("Named") ?? item.string("Resource", "name")
        let matches = annotated.filter { candidate in
            guard candidate.hasAny(Self.componentAnnotations),
                  candidate.declaration.name == type || candidate.declaration.conformances.contains(type)
                    || candidate.type == type else { return false }
            return qualifier.map { Self.isNamed(candidate, $0) } ?? true
        }
        let name = [type, qualifier].compactMap { $0 }.joined(separator: " · ")
        return relationship("Inject \(name) · Runtime binding unverified", from: item, to: matches.map(\.declaration))
    }

    /// A component's name is the one its annotation gives, or its type's name starting in lower case.
    private static func isNamed(_ component: Annotated, _ name: String) -> Bool {
        let typeName = component.declaration.name
        return (componentAnnotations + ["Qualifier"]).contains { component.string($0) == name }
            || typeName.prefix(1).lowercased() + typeName.dropFirst() == name
    }

    private func table(_ item: Annotated) -> JavaRelationship? {
        guard item.hasAny(["Entity", "Table"]) else { return nil }
        let name = item.string("Table", "name") ?? item.declaration.name
        return relationship("Table \(name)", from: item, schemaWord: name)
    }

    private func columns(_ item: Annotated) -> [JavaRelationship] {
        ["Column", "JoinColumn"].filter(item.has).map { annotation in
            let name = item.string(annotation, "name") ?? item.declaration.name
            return relationship("\(annotation) \(name)", from: item, schemaWord: name)
        }
    }

    private func associations(_ item: Annotated) -> [JavaRelationship] {
        Self.associations.filter(item.has).map { association in
            let type = item.type ?? ""
            let inverse = item.string(association, "mappedBy")
            let entities = annotated.filter { $0.declaration.name == type && $0.has("Entity") }.map(\.declaration)
            let fields = Set(entities.map(\.qualifiedName)).flatMap { fieldsByOwner[$0] ?? [] }.filter { $0.name == inverse }
            let name = [type, inverse].compactMap { $0 }.joined(separator: ".")
            return relationship("\(association) → \(name)", from: item, to: entities + fields)
        }
    }
}
