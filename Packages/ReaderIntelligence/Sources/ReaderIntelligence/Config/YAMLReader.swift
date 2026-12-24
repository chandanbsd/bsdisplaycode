import Foundation

/// Reads YAML files, and the names that Compose files, GitHub workflows, GitLab and CircleCI pipelines give to their
/// parts.
enum YAMLReader {
    /// `pnpm-lock.yaml` and `pubspec.lock`
    private static let lockFile = TextPattern(#"(^|[-._])lock([-._]|$)"#)
    /// How deep the outline of a file goes: `services`, and `web` in it.
    private static let outlineDepth = 2

    /// A value or key that names something declared elsewhere in the file. `*` stands for any key or list item.
    private struct NameRule {
        let path: [String]
        /// The key that has the declarations under it. `nil` for keys at the top of the file.
        let owner: String?

        init(_ path: String, in owner: String?) {
            self.path = path.split(separator: ".").map(String.init)
            self.owner = owner
        }
    }

    private static let nameRules = [
        // Compose.
        NameRule("services.*.depends_on.*", in: "services"), NameRule("services.*.links.*", in: "services"),
        NameRule("services.*.volumes_from.*", in: "services"), NameRule("services.*.extends", in: "services"),
        NameRule("services.*.networks.*", in: "networks"), NameRule("services.*.volumes.*", in: "volumes"),
        NameRule("services.*.volumes.[].source", in: "volumes"), NameRule("services.*.secrets.*", in: "secrets"),
        NameRule("services.*.secrets.[].source", in: "secrets"), NameRule("services.*.configs.*", in: "configs"),
        NameRule("services.*.configs.[].source", in: "configs"),
        // GitHub Actions.
        NameRule("jobs.*.needs", in: "jobs"), NameRule("jobs.*.needs.*", in: "jobs"),
        // GitLab CI.
        NameRule("*.extends", in: nil), NameRule("*.extends.*", in: nil), NameRule("*.needs.*", in: nil),
        NameRule("*.needs.[].job", in: nil), NameRule("*.dependencies.*", in: nil),
        // CircleCI.
        NameRule("workflows.*.jobs.*", in: "jobs"), NameRule("workflows.*.jobs.[].*.requires.*", in: "jobs"),
    ]

    static func read(_ source: String, path: String) -> ConfigContents {
        let text = ConfigText(source)
        let (entries, spans) = YAMLScanner.scan(text)
        var contents = ConfigContents(text: text, language: .yaml, path: path)
        contents.color(spans)
        outline(entries, isLockFile: lockFile.matches((path as NSString).lastPathComponent), into: &contents)
        follow(entries, into: &contents)
        return contents
    }

    // MARK: - Outline

    private static func outline(_ entries: [YAMLScanner.Entry], isLockFile: Bool, into contents: inout ConfigContents) {
        // Lock files are written by tools and have thousands of keys that nobody looks for.
        guard !isLockFile else { return }
        for document in Dictionary(grouping: entries, by: \.document).sorted(by: { $0.key < $1.key }).map(\.value) {
            let resource = kubernetesResource(in: document)
            if let resource { contents.declare(resource.name, at: resource.range, as: .module, signature: resource.title) }
            for entry in document {
                if entry.kind == .anchor {
                    let owner = entry.path.prefix(outlineDepth).joined(separator: ".")
                    contents.declare(entry.text, at: entry.range, as: .variable, in: owner.isEmpty ? nil : owner)
                }
                guard entry.kind == .key, entry.path.count <= outlineDepth, !entry.path.contains(YAMLScanner.item) else { continue }
                let owner = ([resource?.name].compactMap { $0 } + entry.path.dropLast()).joined(separator: ".")
                contents.declare(entry.text, at: entry.range, as: .property, in: owner.isEmpty ? nil : owner)
            }
        }
    }

    /// The object that a Kubernetes document describes, such as `Deployment web`, from the document's first key on.
    private static func kubernetesResource(
        in document: [YAMLScanner.Entry]
    ) -> (name: String, title: String, range: Range<Int>)? {
        func value(_ path: String...) -> YAMLScanner.Entry? { document.first { $0.kind == .scalar && $0.path == path } }
        guard value("apiVersion") != nil, let kind = value("kind"), let name = value("metadata", "name"),
              let first = document.first(where: { $0.kind == .key }) else { return nil }
        return (name.text, "\(kind.text) \(name.text)", first.range)
    }

    // MARK: - Names and files

    private static func follow(_ entries: [YAMLScanner.Entry], into contents: inout ConfigContents) {
        let topKeys = Set(entries.filter { $0.kind == .key && $0.path.count == 1 }.map(\.text))
        let builds = composeBuilds(in: entries)
        for entry in entries {
            switch entry.kind {
            case .anchor:
                break
            case .alias:
                contents.refer(to: "&" + entry.text.dropFirst(), at: entry.range, in: .nearest)
            case .key:
                guard let rule = nameRules.first(where: { $0.path.last == "*" && matches(entry.path, $0.path) }),
                      rule.owner != nil || topKeys.contains(entry.text) else { continue }
                contents.refer(to: entry.text, at: entry.range, in: ConfigScope(owner: rule.owner))
            case .scalar:
                if followBuild(entry, builds: builds, into: &contents) || followName(entry, entries, topKeys, into: &contents) {
                    continue
                }
                // A volume is a folder or file here, a colon, and where the container sees it.
                let host = ConfigPath.host(ofVolume: entry.text)
                let isVolume = host.hasPrefix(".") && host.count < entry.text.count
                let path = isVolume ? host : entry.text
                guard ConfigPath.namesFile(path), entry.path.last != "image" else { continue }
                contents.refer(toFile: path, at: entry.range.prefix(path.utf16.count))
            }
        }
    }

    private static func followName(
        _ entry: YAMLScanner.Entry, _ entries: [YAMLScanner.Entry], _ topKeys: Set<String>, into contents: inout ConfigContents
    ) -> Bool {
        let path = entry.path
        // `extends: {file: common.yml, service: base}`
        if matches(path, ["services", "*", "extends", "service"]) {
            let file = entries.first { $0.document == entry.document && $0.path == path.dropLast() + ["file"] && $0.kind == .scalar }
            contents.refer(to: entry.text, at: entry.range, in: ConfigScope(file: file?.text, owner: "services"))
            return true
        }
        // `network_mode: "service:web"`
        if matches(path, ["services", "*", "network_mode"]), entry.text.hasPrefix("service:") {
            let name = String(entry.text.dropFirst("service:".count))
            contents.refer(to: name, at: entry.range.suffix(name.utf16.count), in: ConfigScope(owner: "services"))
            return true
        }
        let rule = nameRules.first { rule in
            matches(path, rule.path) && (rule.path.last != "*" || path.last == YAMLScanner.item)
        }
        // `data:/var/lib/data` and `db:database` start with the name.
        let name = ConfigPath.host(ofVolume: entry.text)
        guard let rule, !name.isEmpty, !name.contains(where: { "./~$ ".contains($0) }) || topKeys.contains(name),
              rule.owner != nil || topKeys.contains(name) else { return false }
        contents.refer(to: name, at: entry.range.prefix(name.utf16.count), in: ConfigScope(owner: rule.owner))
        return true
    }

    private static func matches(_ path: [String], _ pattern: [String]) -> Bool {
        path.count == pattern.count && zip(path, pattern).allSatisfy { $1 == "*" || $0 == $1 }
    }

    // MARK: - Compose builds

    private struct Build {
        var context = "."
        var dockerfile = "Dockerfile"

        var path: String { context == "." ? dockerfile : WorkspacePath.joining(context, dockerfile) }
    }

    /// The Dockerfile of each service that is built, by the path to its `build` key.
    private static func composeBuilds(in entries: [YAMLScanner.Entry]) -> [[String]: Build] {
        var builds: [[String]: Build] = [:]
        for entry in entries where entry.kind == .scalar && entry.path.count == 4 && matches(entry.path, ["services", "*", "build", "*"]) {
            let build = Array(entry.path.dropLast())
            switch entry.path[3] {
            case "context": builds[build, default: Build()].context = entry.text
            case "dockerfile": builds[build, default: Build()].dockerfile = entry.text
            default: break
            }
        }
        return builds
    }

    /// The folder a service is built from, its Dockerfile and the stage in it.
    private static func followBuild(
        _ entry: YAMLScanner.Entry, builds: [[String]: Build], into contents: inout ConfigContents
    ) -> Bool {
        let isShort = matches(entry.path, ["services", "*", "build"])
        guard isShort || matches(entry.path, ["services", "*", "build", "*"]) else { return false }
        let build = builds[Array(entry.path.prefix(3))] ?? Build()
        switch isShort ? "context" : entry.path[3] {
        case "context" where entry.text == "." || ConfigPath.isPlain(entry.text):
            contents.refer(toFile: isShort ? entry.text : build.path, at: entry.range)
        case "dockerfile" where ConfigPath.isPlain(entry.text):
            contents.refer(toFile: build.path, at: entry.range)
        case "target":
            contents.refer(to: entry.text, at: entry.range, in: ConfigScope(file: build.path, owner: nil))
        default:
            return false
        }
        return true
    }
}
