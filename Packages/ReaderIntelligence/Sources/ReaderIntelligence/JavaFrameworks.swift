import Foundation

public struct JavaRelationship: Identifiable, Sendable {
    public var id: String { origin.id + ":" + label }
    public let label: String
    public let origin: NavigationTarget
    public let candidates: [NavigationTarget]
}

/// Derived only from indexed annotations. No container startup or reflection.
public enum JavaFrameworks {
    public static func relationships(_ files: [FileIndexSnapshot], schemas: [String: String] = [:]) -> [JavaRelationship] {
        var resources: [String: [NavigationTarget]] = [:]
        let identifiers = try! NSRegularExpression(pattern: #"[A-Za-z_][A-Za-z_0-9]*"#)
        for (path, sql) in schemas {
            var offset = 0
            for (line, value) in sql.components(separatedBy: "\n").enumerated() {
                let text = value as NSString
                for match in identifiers.matches(in: value, range: NSRange(location: 0, length: text.length)) {
                    let name = text.substring(with: match.range)
                    resources[name.lowercased(), default: []].append(NavigationTarget(
                        title: name, subtitle: "\(path):\(line+1)", filePath: path, offset: offset + match.range.location,
                        line: line+1, symbolKind: .resource, destinationKind: .resource))
                }
                offset += text.length + 1
            }
        }
        var annotations: [String: [String: String]] = [:]
        var types: [String: String] = [:]
        var fieldsByOwner: [String: [SymbolDeclaration]] = [:]
        var declarations: [SymbolDeclaration] = []
        var owners: [String: [String: String]] = [:]
        for file in files {
            guard let java = file.java else { continue }
            for decl in file.declarations {
                if let owner = decl.enclosingSymbol, decl.kind == .property {
                    fieldsByOwner[owner, default: []].append(decl)
                }
                let pos = decl.range.offset
                guard let attributes = java.annotations[pos] else { continue }
                annotations[decl.id] = attributes
                types[decl.id] = java.types[pos]
                owners[decl.filePath + ":" + decl.qualifiedName] = attributes
                declarations.append(decl)
            }
        }
        func literal(_ value: String?, key: String = "value") -> String? {
            guard let value else { return nil }
            for part in value.components(separatedBy: ",") {
                var text = part
                if text.hasPrefix(key + "=") { text = String(text.dropFirst(key.count + 1)) }
                if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2,
                   !text.dropFirst().dropLast().contains("\"") {
                    return String(text.dropFirst().dropLast())
                }
            }
            return nil
        }
        func route(_ args: String?) -> String? {
            guard let args, !args.isEmpty else { return "" }
            return literal(args) ?? literal(args, key: "path") ?? (args.hasPrefix("method=") ? "" : nil)
        }
        let beans = ["Service", "Component", "Repository", "Named", "ApplicationScoped", "RequestScoped", "Singleton", "Bean"]
        let associations = ["OneToOne", "OneToMany", "ManyToOne", "ManyToMany"]
        let verbs = ["GET", "POST", "PUT", "DELETE", "PATCH", "HEAD", "OPTIONS"]
        var results: [JavaRelationship] = []
        for d in declarations {
            let a = annotations[d.id] ?? [:]
            let parent = owners[d.filePath + ":" + (d.enclosingSymbol ?? "")] ?? [:]
            func add(_ label: String, _ candidates: [SymbolDeclaration] = [], resource: String = "") {
                results.append(JavaRelationship(label: label, origin: NavigationTarget(declaration: d),
                    candidates: candidates.map { NavigationTarget(declaration: $0) } + (resources[resource.lowercased()] ?? [])))
            }
            if d.kind == .method {
                let spring = verbs.first { a[$0.capitalized + "Mapping"] != nil }
                let jakarta = verbs.first { a[$0] != nil }
                if spring != nil || jakarta != nil || a["RequestMapping"] != nil {
                    let mapping = spring.flatMap { a[$0.capitalized + "Mapping"] } ?? a["RequestMapping"] ?? a["Path"]
                    let verb = spring ?? jakarta ?? verbs.first { mapping?.contains("RequestMethod." + $0) == true } ?? "ANY"
                    if let prefix = route(parent["RequestMapping"] ?? parent["Path"]), let suffix = route(mapping) {
                        let path = [prefix, suffix].flatMap { $0.split(separator: "/") }.joined(separator: "/")
                        add(verb + " /" + path)
                    } else { add(verb + " · Computed path unavailable") }
                }
            }
            if a["Autowired"] != nil || a["Inject"] != nil || a["Resource"] != nil {
                let type = types[d.id] ?? d.name
                let qualifier = literal(a["Qualifier"] ?? a["Named"]) ?? literal(a["Resource"], key: "name")
                let matches = declarations.filter { candidate in
                    guard let meta = annotations[candidate.id], beans.contains(where: { meta[$0] != nil }),
                          candidate.name == type || candidate.conformances.contains(type) || types[candidate.id] == type else { return false }
                    guard let qualifier else { return true }
                    return (beans + ["Qualifier"]).contains { literal(meta[$0]) == qualifier }
                        || candidate.name.prefix(1).lowercased() + candidate.name.dropFirst() == qualifier
                }
                add("Inject " + type + (qualifier.map { " · " + $0 } ?? "") + " · Runtime binding unverified", matches)
            }
            if a["Entity"] != nil || a["Table"] != nil {
                let table = literal(a["Table"], key: "name") ?? d.name
                add("Table " + table, resource: table)
            }
            for key in ["Column", "JoinColumn"] where a[key] != nil {
                let column = literal(a[key], key: "name") ?? d.name
                add(key + " " + column, resource: column)
            }
            for key in associations where a[key] != nil {
                let inverse = literal(a[key], key: "mappedBy")
                let target = types[d.id] ?? ""
                let entities = declarations.filter { $0.name == target && annotations[$0.id]?["Entity"] != nil }
                let names = Set(entities.map(\.qualifiedName))
                let fields = names.flatMap { fieldsByOwner[$0] ?? [] }.filter { $0.name == inverse }
                add(key + " → " + target + (inverse.map { "." + $0 } ?? ""), entities + fields)
            }
        }
        return results.sorted { $0.label < $1.label }
    }
}
