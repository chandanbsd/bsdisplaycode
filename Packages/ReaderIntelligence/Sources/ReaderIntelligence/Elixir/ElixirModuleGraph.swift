import Foundation

/// What the modules of a workspace bring into each other with `use`, and which module each template belongs to.
///
/// `use MyAppWeb, :controller` puts the code in the `quote` of `MyAppWeb.controller/0` into the module that says it. The
/// graph finds the directives in that code without running anything.
struct ElixirModuleGraph: Sendable {
    private static let maxDepth = 8

    /// What one `use` brings along: aliases and imports, and every module that is used on the way, the nearest first.
    struct Expansion: Sendable {
        var directives: [ElixirFileFacts.Directive] = []
        var modules: [String] = []
    }

    private struct Key: Hashable {
        let module: String
        let argument: String?
    }

    /// A module in a file.
    struct Home: Sendable {
        let file: String
        let module: String
        /// The last place in the module, where everything at its top can be seen.
        let offset: Int
    }

    private var expansions: [Key: Expansion] = [:]
    private(set) var templateHomes: [String: Home] = [:]

    init(table: SymbolTable) {
        let files = table.files(in: .elixir)
        for file in files {
            for directive in file.elixir?.directives ?? [] where directive.kind == .use {
                let key = Key(module: directive.module, argument: directive.argument)
                if expansions[key] == nil { expansions[key] = Self.expand(key, in: table) }
            }
        }
        let templates = table.paths(of: .elixirTemplate)
        guard !templates.isEmpty else { return }
        for file in files { addViews(of: file, among: templates) }
        for file in files { addTemplates(of: file, among: templates) }
    }

    func expansion(of directive: ElixirFileFacts.Directive) -> Expansion {
        expansions[Key(module: directive.module, argument: directive.argument)] ?? Expansion(modules: [directive.module])
    }

    // MARK: - Use

    private static func expand(_ key: Key, in table: SymbolTable) -> Expansion {
        var result = Expansion()
        var visited: Set<Key> = []
        var pending = [(key: key, depth: 0)]
        while let (key, depth) = pending.popLast() {
            guard depth < maxDepth, visited.insert(key).inserted else { continue }
            result.modules.append(key.module)
            let name = ElixirNames.lastPart(of: key.module)
            for declaration in table.declarations[name] where declaration.qualifiedName == key.module && declaration.language == .elixir {
                guard let facts = table.files[declaration.filePath]?.elixir else { continue }
                let quotes = Self.quotes(of: key, in: facts)
                // A module that uses the template for test cases brings what every test case has.
                if facts.directives.contains(where: { $0.kind == .use && $0.module == "ExUnit.CaseTemplate" && $0.quotedIn == nil }) {
                    pending.append((Key(module: "ExUnit.Case", argument: nil), depth + 1))
                }
                for directive in facts.directives where directive.quotedIn.map(quotes.contains) == true {
                    if directive.kind == .use {
                        pending.append((Key(module: directive.module, argument: directive.argument), depth + 1))
                    } else {
                        result.directives.append(directive)
                    }
                }
            }
        }
        return result
    }

    /// The functions whose quoted code a `use` leads to: `__using__`, the one its argument names, and those they call. A
    /// quote in no function is the one of ExUnit's `using do`.
    private static func quotes(of key: Key, in facts: ElixirFileFacts) -> Set<String> {
        let quoting = Set(facts.directives.compactMap(\.quotedIn)).union(facts.quotedCalls.keys)
        func functions(_ name: String) -> [String] { quoting.filter { ElixirNames.withoutArity($0) == "\(key.module).\(name)" } }
        var found: Set<String> = [key.module]
        var pending = functions("__using__") + (key.argument.map(functions) ?? [])
        while let name = pending.popLast() {
            guard found.insert(name).inserted else { continue }
            pending += (facts.quotedCalls[name] ?? []).flatMap(functions)
        }
        return found
    }

    // MARK: - Templates

    private static func home(_ module: ElixirFileFacts.Module, in file: FileIndexSnapshot) -> Home {
        Home(file: file.filePath, module: module.name, offset: max(module.start, module.end - 1))
    }

    /// `MyAppWeb.PageView` has the templates in `templates/page`. Of several such modules the one nearest to them counts.
    private mutating func addViews(of file: FileIndexSnapshot, among templates: Set<String>) {
        for module in file.elixir?.modules ?? [] where module.name.hasSuffix("View") {
            let folder = ValueTransform.snakeCase.apply(to: String(ElixirNames.lastPart(of: module.name).dropLast("View".count)))
            guard !folder.isEmpty else { continue }
            for path in templates {
                let parts = path.split(separator: "/")
                guard parts.count >= 3, parts[parts.count - 2] == folder, parts[parts.count - 3] == "templates" else { continue }
                if let known = templateHomes[path], known.file.commonPrefix(with: path).count >= file.filePath.commonPrefix(with: path).count {
                    continue
                }
                templateHomes[path] = Self.home(module, in: file)
            }
        }
    }

    /// `embed_templates "page_html/*"` names the templates of a module. One that has the name of a module's file, such as
    /// `show.html.heex` beside `show.ex`, belongs to that module.
    private mutating func addTemplates(of file: FileIndexSnapshot, among templates: Set<String>) {
        guard let facts = file.elixir, let last = facts.modules.last else { return }
        let path = file.filePath as NSString
        let beside = path.deletingPathExtension + ".html.heex"
        if templates.contains(beside), let first = facts.modules.first { templateHomes[beside] = Self.home(first, in: file) }
        for template in facts.templates {
            let folder = WorkspacePath.joining(path.deletingLastPathComponent, template.pattern)
            // A pattern is a path in which `*` stands for a part of one name. The extensions are left out of it.
            guard let expression = try? WorkspacePathPattern("{value}.*", value: folder.replacingOccurrences(of: "*", with: ""), transforms: [])
            else { continue }
            let module = facts.modules.last { $0.name == template.module } ?? last
            for path in templates {
                let matches = folder.contains("*")
                    ? (path as NSString).deletingLastPathComponent == (folder as NSString).deletingLastPathComponent
                    : !expression.matches(in: [path]).isEmpty
                if matches { templateHomes[path] = Self.home(module, in: file) }
            }
        }
    }
}
