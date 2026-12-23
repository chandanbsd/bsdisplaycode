import Foundation

public enum PythonPackageName {
    /// PEP 503: lower case, with runs of `-`, `_` and `.` collapsed to one `-`.
    public static func normalize(_ name: String) -> String {
        var result = ""
        var pendingSeparator = false
        for character in name.lowercased() {
            if character == "-" || character == "_" || character == "." {
                pendingSeparator = !result.isEmpty
            } else {
                if pendingSeparator { result.append("-") }
                pendingSeparator = false
                result.append(character)
            }
        }
        return result
    }
}

public enum PythonRequirementParser {
    /// Parses one PEP 508 requirement: `name[extra]>=1,<2 ; marker`, or `name @ url`.
    public static func parse(_ text: String, group: String = "main") -> PythonDependency? {
        var rest = Substring(text.trimmingCharacters(in: .whitespaces))
        guard let first = rest.first, first.isLetter || first.isNumber else { return nil }
        let nameEnd = rest.firstIndex { !($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == "_") } ?? rest.endIndex
        let name = String(rest[..<nameEnd])
        rest = rest[nameEnd...].drop { $0 == " " }

        var extras: [String] = []
        if rest.first == "[", let close = rest.firstIndex(of: "]") {
            extras = rest[rest.index(after: rest.startIndex)..<close].split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            rest = rest[rest.index(after: close)...].drop { $0 == " " }
        }

        // What follows the name must be a specifier, a marker, a URL reference or nothing. Anything else,
        // such as the `+` of `git+https://...`, means this is not a name-and-specifier requirement.
        if let next = rest.first, !"<>=!~(@;,".contains(next) { return nil }

        var marker: String?
        if let semicolon = rest.firstIndex(of: ";") {
            marker = rest[rest.index(after: semicolon)...].trimmingCharacters(in: .whitespaces)
            rest = rest[..<semicolon]
        }
        var specifier = rest.trimmingCharacters(in: .whitespaces)
        var source: String?
        if specifier.hasPrefix("@") {
            source = specifier.dropFirst().trimmingCharacters(in: .whitespaces)
            specifier = ""
        }
        if specifier.hasPrefix("(") && specifier.hasSuffix(")") { specifier = String(specifier.dropFirst().dropLast()) }
        return PythonDependency(
            name: name, displayName: name, extras: extras, specifier: specifier,
            marker: marker?.isEmpty == true ? nil : marker, group: group,
            pinnedVersion: exactVersion(in: specifier), source: source
        )
    }

    /// The version of a specifier that is exactly one `==` clause with no wildcard.
    public static func exactVersion(in specifier: String) -> String? {
        let compact = specifier.replacingOccurrences(of: " ", with: "")
        guard compact.hasPrefix("=="), !compact.contains(","), !compact.contains("*") else { return nil }
        let version = compact.drop { $0 == "=" }
        guard let first = version.first, first.isNumber || first == "v" else { return nil }
        return String(version)
    }
}

public enum PythonProjectParsers {
    public static func parsePyproject(_ text: String, filePath: String) -> PythonProjectInfo {
        let document = TOMLValue.table(TOMLDocument.parse(text))
        let directory = (filePath as NSString).deletingLastPathComponent
        func inDirectory(_ relative: String) -> String {
            var cleaned = relative
            while cleaned.hasPrefix("./") { cleaned.removeFirst(2) }
            if cleaned == "." || cleaned.isEmpty { return directory }
            return directory.isEmpty ? cleaned : "\(directory)/\(cleaned)"
        }

        let project = document["project"]
        let poetry = document[path: "tool", "poetry"]
        let uv = document[path: "tool", "uv"]

        var dependencies: [PythonDependency] = []
        var entryPoints: [PythonEntryPoint] = []
        var roots: [String] = []

        // PEP 621.
        for item in project?["dependencies"]?.arrayValue ?? [] {
            if let text = item.stringValue, let dependency = PythonRequirementParser.parse(text) { dependencies.append(dependency) }
        }
        for (extra, items) in (project?["optional-dependencies"]?.tableValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            for item in items.arrayValue ?? [] {
                if let text = item.stringValue, let dependency = PythonRequirementParser.parse(text, group: "optional:\(extra)") {
                    dependencies.append(dependency)
                }
            }
        }
        // PEP 735 dependency groups, and uv's dev dependencies.
        for (group, items) in (document["dependency-groups"]?.tableValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            for item in items.arrayValue ?? [] {
                if let text = item.stringValue, let dependency = PythonRequirementParser.parse(text, group: "group:\(group)") {
                    dependencies.append(dependency)
                }
            }
        }
        for item in uv?["dev-dependencies"]?.arrayValue ?? [] {
            if let text = item.stringValue, let dependency = PythonRequirementParser.parse(text, group: "dev") {
                dependencies.append(dependency)
            }
        }
        for (kind, key) in [("console", "scripts"), ("gui", "gui-scripts")] {
            for (name, target) in (project?[key]?.tableValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                if let target = target.stringValue { entryPoints.append(entryPoint(name, target, kind)) }
            }
        }
        for (group, entries) in (project?["entry-points"]?.tableValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            for (name, target) in (entries.tableValue ?? [:]).sorted(by: { $0.key < $1.key }) {
                if let target = target.stringValue { entryPoints.append(entryPoint(name, target, group)) }
            }
        }

        // Poetry.
        var requiresPython = project?["requires-python"]?.stringValue
        func poetryDependencies(_ table: [String: TOMLValue]?, group: String) {
            for (name, value) in (table ?? [:]).sorted(by: { $0.key < $1.key }) {
                if name.lowercased() == "python" {
                    if requiresPython == nil { requiresPython = value.stringValue ?? value["version"]?.stringValue }
                    continue
                }
                dependencies.append(poetryDependency(name: name, value: value, group: group))
            }
        }
        poetryDependencies(poetry?["dependencies"]?.tableValue, group: "main")
        poetryDependencies(poetry?["dev-dependencies"]?.tableValue, group: "dev")
        for (groupName, value) in (poetry?["group"]?.tableValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            poetryDependencies(value["dependencies"]?.tableValue, group: "group:\(groupName)")
        }
        for (name, target) in (poetry?["scripts"]?.tableValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            if let target = target.stringValue { entryPoints.append(entryPoint(name, target, "console")) }
        }

        // Source roots from the tools that declare them.
        for item in document[path: "tool", "setuptools", "packages", "find", "where"]?.arrayValue ?? [] {
            if let root = item.stringValue { roots.append(inDirectory(root)) }
        }
        if let root = document[path: "tool", "setuptools", "package-dir", ""]?.stringValue { roots.append(inDirectory(root)) }
        for item in poetry?["packages"]?.arrayValue ?? [] {
            if let root = item["from"]?.stringValue { roots.append(inDirectory(root)) }
        }
        for item in document[path: "tool", "hatch", "build", "targets", "wheel", "packages"]?.arrayValue ?? [] {
            if let package = item.stringValue, package.contains("/") {
                roots.append(inDirectory((package as NSString).deletingLastPathComponent))
            }
        }
        for item in document[path: "tool", "pytest", "ini_options", "pythonpath"]?.arrayValue ?? [] {
            if let root = item.stringValue { roots.append(inDirectory(root)) }
        }
        for item in document[path: "tool", "pyright", "extraPaths"]?.arrayValue ?? [] {
            if let root = item.stringValue { roots.append(inDirectory(root)) }
        }

        let manager: PythonPackageManager = poetry != nil ? .poetry : (uv != nil ? .uv : .pip)
        let members = (uv?["workspace"]?["members"]?.arrayValue ?? []).compactMap(\.stringValue)
        var seenRoots = Set<String>()
        return PythonProjectInfo(
            filePath: filePath,
            name: project?["name"]?.stringValue ?? poetry?["name"]?.stringValue,
            version: project?["version"]?.stringValue ?? poetry?["version"]?.stringValue,
            requiresPython: requiresPython,
            buildBackend: document[path: "build-system", "build-backend"]?.stringValue,
            manager: manager,
            dependencies: dependencies,
            entryPoints: entryPoints,
            sourceRoots: roots.filter { seenRoots.insert($0).inserted },
            workspaceMembers: members
        )
    }

    private static func entryPoint(_ name: String, _ target: String, _ kind: String) -> PythonEntryPoint {
        let withoutExtras = target.split(separator: "[", maxSplits: 1).first.map(String.init) ?? target
        return PythonEntryPoint(name: name, target: withoutExtras.trimmingCharacters(in: .whitespaces), kind: kind)
    }

    private static func poetryDependency(name: String, value: TOMLValue, group: String) -> PythonDependency {
        var specifier = ""
        var extras: [String] = []
        var source: String?
        var marker: String?
        switch value {
        case .string(let text):
            specifier = text
        case .table(let table):
            specifier = table["version"]?.stringValue ?? ""
            extras = (table["extras"]?.arrayValue ?? []).compactMap(\.stringValue)
            source = table["git"]?.stringValue ?? table["url"]?.stringValue ?? table["path"]?.stringValue
            marker = table["markers"]?.stringValue
        case .array(let alternatives):
            specifier = alternatives.compactMap { $0["version"]?.stringValue }.joined(separator: " | ")
        default:
            break
        }
        // Poetry reads a bare version such as `1.2.3` as an exact pin. `^`, `~` and `>=` are ranges.
        let bare = specifier.trimmingCharacters(in: .whitespaces)
        var pinned = PythonRequirementParser.exactVersion(in: bare)
        if pinned == nil, let first = bare.first, first.isNumber, !bare.contains("*"), !bare.contains(","), !bare.contains(" ") {
            pinned = bare
        }
        return PythonDependency(
            name: name, displayName: name, extras: extras, specifier: specifier, marker: marker, group: group,
            pinnedVersion: pinned, source: source
        )
    }

    /// A `requirements.txt` or constraints file: requirements, `-r` and `-c` includes. Options for indexes
    /// and hashes are ignored, and so is every line that is not a requirement.
    public static func parseRequirements(_ text: String, filePath: String) -> PythonRequirementsFile {
        let directory = (filePath as NSString).deletingLastPathComponent
        func resolve(_ relative: String) -> String {
            var parts = directory.split(separator: "/").map(String.init)
            for component in relative.split(separator: "/") {
                if component == ".." { _ = parts.popLast() } else if component != "." { parts.append(String(component)) }
            }
            return parts.joined(separator: "/")
        }

        var logicalLines: [String] = []
        var carry = ""
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            var line = String(raw)
            if line.hasSuffix("\\") {
                carry += String(line.dropLast()) + " "
                continue
            }
            line = carry + line
            carry = ""
            logicalLines.append(line)
        }
        if !carry.isEmpty { logicalLines.append(carry) }

        var requirements: [PythonDependency] = []
        var includes: [String] = []
        var constraints: [String] = []
        for var line in logicalLines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("#") { continue }
            if let comment = line.range(of: " #") { line = String(line[..<comment.lowerBound]) }
            line = line.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if let hashes = line.range(of: " --hash") { line = String(line[..<hashes.lowerBound]) }

            if line.hasPrefix("-") {
                let option = line.split(separator: " ", maxSplits: 1).map(String.init)
                let flag = option[0]
                let argument = option.count > 1 ? option[1].trimmingCharacters(in: .whitespaces) : ""
                switch flag {
                case "-r", "--requirement": if !argument.isEmpty { includes.append(resolve(argument)) }
                case "-c", "--constraint": if !argument.isEmpty { constraints.append(resolve(argument)) }
                case _ where flag.hasPrefix("--requirement="): includes.append(resolve(String(flag.dropFirst("--requirement=".count))))
                case _ where flag.hasPrefix("--constraint="): constraints.append(resolve(String(flag.dropFirst("--constraint=".count))))
                default: break
                }
                continue
            }
            if let dependency = PythonRequirementParser.parse(line) {
                requirements.append(dependency)
            } else if let egg = line.range(of: "#egg=") {
                // A direct reference names its distribution in the `egg` fragment.
                let name = line[egg.upperBound...].prefix { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "." }
                if !name.isEmpty {
                    requirements.append(PythonDependency(name: String(name), source: String(line[..<egg.lowerBound])))
                }
            }
        }
        return PythonRequirementsFile(filePath: filePath, requirements: requirements, includes: includes, constraints: constraints)
    }

    /// `uv.lock` and `poetry.lock` share the `[[package]]` shape: a name, a version and a source.
    public static func parseLockFile(_ text: String, filePath: String) -> [PythonLockedPackage] {
        let document = TOMLDocument.parse(text)
        var result: [PythonLockedPackage] = []
        for package in document["package"]?.arrayValue ?? [] {
            guard let name = package["name"]?.stringValue else { continue }
            var source = PythonLockedPackage.Source.registry
            if let uvSource = package["source"]?.tableValue {
                if uvSource["git"] != nil { source = .git }
                else if uvSource["url"] != nil { source = .url }
                else if uvSource["registry"] == nil { source = .path }
            }
            if let kind = package[path: "source", "type"]?.stringValue {
                switch kind {
                case "git": source = .git
                case "directory", "file": source = .path
                case "url": source = .url
                default: source = .registry
                }
            }
            result.append(PythonLockedPackage(
                name: name, version: package["version"]?.stringValue, source: source, lockFile: filePath
            ))
        }
        return result
    }

    /// `.python-version` holds a version per line; the first is the one `pyenv` and `uv` use first.
    public static func parsePythonVersionFile(_ text: String) -> String? {
        text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// True for the file names that hold requirement lists.
    public static func isRequirementsFile(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        guard name.hasSuffix(".txt") else { return false }
        let directory = ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent.lowercased()
        return name.contains("requirements") || name.contains("constraints")
            || directory == "requirements" || directory == "constraints"
    }
}
