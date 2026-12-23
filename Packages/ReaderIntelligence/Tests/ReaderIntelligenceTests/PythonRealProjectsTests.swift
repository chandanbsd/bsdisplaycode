import Foundation
import Testing
@testable import ReaderIntelligence

/// Indexes real checkouts and reports time, memory and navigation outcomes. Skipped unless
/// `PYTHON_REAL_PROJECTS` names a directory that holds the checkouts, so CI stays hermetic.
@Suite("PythonRealProjects", .enabled(if: ProcessInfo.processInfo.environment["PYTHON_REAL_PROJECTS"] != nil))
struct PythonRealProjectsTests {
    /// `PYTHON_REAL_ONLY=django` runs one project, so its peak memory is its own.
    static var projects: [String] {
        let all = ["requests", "flask", "sqlalchemy", "fastapi", "django"]
        guard let only = ProcessInfo.processInfo.environment["PYTHON_REAL_ONLY"] else { return all }
        return all.filter { only.split(separator: ",").map(String.init).contains($0) }
    }

    private var root: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["PYTHON_REAL_PROJECTS"] ?? "/nonexistent") }

    private func peakMemory() -> Int {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Int(usage.ru_maxrss)
    }

    /// Workspace-relative paths of the readable files under `directory`, as the app's folder walk lists them.
    private func files(under directory: URL) -> [String] {
        let registry = LanguageRegistry.builtIn
        var result: [String] = []
        let skipped = LanguageRegistry.excludedDirectoryNames.union([".git", ".tox", ".venv", "venv", "node_modules"])
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        while let url = enumerator?.nextObject() as? URL {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if skipped.contains(url.lastPathComponent) { enumerator?.skipDescendants() }
                continue
            }
            let relative = String(url.path.dropFirst(directory.path.count + 1))
            if registry.isReadableFile(path: relative) { result.append(relative) }
        }
        return result.sorted()
    }

    private struct Loaded {
        let index: WorkspaceIndex
        let paths: [String]
        let pythonFiles: Int
        let lines: Int
        let seconds: Double
        let declarations: Int
    }

    private func load(_ project: String, subfolder: String? = nil) async throws -> Loaded {
        let directory = subfolder.map { root.appending(path: project).appending(path: $0) } ?? root.appending(path: project)
        let paths = files(under: directory)
        let provider = PythonLanguageProvider()
        let index = WorkspaceIndex(maxCachedFiles: 50_000)
        var summary = PythonProjectSummary()
        var lines = 0
        var pythonFiles = 0
        var declarations = 0
        let started = Date()
        for path in paths {
            guard let text = try? String(contentsOf: directory.appending(path: path), encoding: .utf8) else { continue }
            switch LanguageRegistry.builtIn.descriptor(forPath: path)?.id {
            case .python:
                lines += text.utf8.reduce(0) { $0 + ($1 == 0x0A ? 1 : 0) }
                pythonFiles += 1
                let snapshot = provider.index(source: text, path: path, contentHash: WorkspaceIndex.contentHash(of: text))
                declarations += snapshot.declarations.count
                await index.upsert(snapshot)
            case .toml where (path as NSString).lastPathComponent == "pyproject.toml":
                summary.projects.append(PythonProjectParsers.parsePyproject(text, filePath: path))
            default:
                break
            }
        }
        await index.setPythonImportRoots(summary.importRoots(workspacePaths: paths))
        return Loaded(index: index, paths: paths, pythonFiles: pythonFiles, lines: lines, seconds: Date().timeIntervalSince(started), declarations: declarations)
    }

    @Test("Indexes large real projects within bounds and reports how references resolve", arguments: PythonRealProjectsTests.projects)
    func largeProjects(project: String) async throws {
        let before = peakMemory()
        let loaded = try await load(project)
        let afterIndex = peakMemory()

        // Persist and reload, as the app does between launches.
        let cache = FileManager.default.temporaryDirectory.appending(path: "real-\(project)-\(UUID().uuidString).json")
        let saveStart = Date()
        // While the index is written, taps and searches must still be answered quickly.
        let finished = CompletionFlag()
        let saving = Task {
            defer { finished.set() }
            try await loaded.index.save(to: cache, workspaceKey: project, revision: "r")
        }
        var duringSave: [Double] = []
        let sampleFile = loaded.paths.first { $0.hasSuffix(".py") }!
        let sampleOffset = await loaded.index.snapshot(for: sampleFile)?.references.first?.range.offset ?? 0
        while !finished.isSet {
            let start = Date()
            _ = await loaded.index.resolveReference(at: sampleOffset, in: sampleFile)
            _ = await loaded.index.searchSymbols(query: "get")
            duringSave.append(Date().timeIntervalSince(start))
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await saving.value
        let saveSeconds = Date().timeIntervalSince(saveStart)
        let worstDuringSave = duringSave.max() ?? 0
        let size = (try? cache.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let reload = WorkspaceIndex(maxCachedFiles: 50_000)
        let loadStart = Date()
        let restored = await reload.load(from: cache, expectedWorkspaceKey: project, expectedRevision: "r")
        let loadSeconds = Date().timeIntervalSince(loadStart)
        try? FileManager.default.removeItem(at: cache)
        #expect(restored)

        // Resolve a deterministic sample of references in the project's own files.
        var resolved = 0, ambiguous = 0, unresolved = 0, external = 0, total = 0
        var durations: [Double] = []
        let pythonPaths = loaded.paths.filter { $0.hasSuffix(".py") }
        let stride = max(1, pythonPaths.count / 150)
        for path in pythonPaths.enumerated().filter({ $0.offset % stride == 0 }).map(\.element) {
            guard let snapshot = await loaded.index.snapshot(for: path) else { continue }
            for reference in snapshot.references.prefix(60) where reference.kind != .importModule {
                let start = Date()
                let resolution = await loaded.index.resolveReference(at: reference.range.offset, in: path)
                durations.append(Date().timeIntervalSince(start))
                total += 1
                switch resolution?.outcome {
                case .resolved?: resolved += 1
                case .ambiguous?: ambiguous += 1
                case .unresolved?, nil: if resolution?.external != nil { external += 1 } else { unresolved += 1 }
                }
            }
        }
        durations.sort()
        let p95 = durations.isEmpty ? 0 : durations[Int(Double(durations.count - 1) * 0.95)]

        let searchStart = Date()
        let hits = await loaded.index.searchSymbols(query: "get")
        let searchSeconds = Date().timeIntervalSince(searchStart)

        print("""
        REAL \(project): \(loaded.pythonFiles) py files, \(loaded.lines) lines, \(loaded.declarations) declarations
        REAL \(project): index \(String(format: "%.2f", loaded.seconds))s, peak RSS \(afterIndex / 1_048_576) MB (was \(before / 1_048_576) MB), \
        cache \(size / 1024) KB save \(String(format: "%.2f", saveSeconds))s (slowest tap or search meanwhile \(String(format: "%.1f", worstDuringSave * 1000)) ms) \
        load \(String(format: "%.2f", loadSeconds))s
        REAL \(project): \(total) refs resolved: \(resolved) resolved, \(ambiguous) ambiguous, \(external) external, \(unresolved) unresolved; \
        p95 \(String(format: "%.2f", p95 * 1000)) ms, symbol search \(hits.count) hits in \(String(format: "%.1f", searchSeconds * 1000)) ms
        """)
        #expect(loaded.pythonFiles > 0 && total > 0)
        #expect(loaded.seconds < 60)
        #expect(p95 < 0.5)
        #expect(worstDuringSave < 0.5)
    }

    private func routes(_ project: String, _ subfolder: String) async throws -> [SymbolDeclaration] {
        let loaded = try await load(project, subfolder: subfolder)
        let rules = FrameworkRuleEngine.builtInPacks.flatMap(\.relations)
        let found = await loaded.index.frameworkRoutes(rules: rules)
        print("REAL \(project)/\(subfolder): \(loaded.pythonFiles) py files, \(found.count) routes, e.g. \(found.prefix(4).map(\.qualifiedName))")
        return found
    }

    @Test("Finds the routes of Flask's tutorial app and follows its templates and endpoints")
    func flaskTutorial() async throws {
        let directory = root.appending(path: "flask/examples/tutorial")
        let loaded = try await load("flask", subfolder: "examples/tutorial")
        let rules = FrameworkRuleEngine.builtInPacks.flatMap(\.relations)
        let found = await loaded.index.frameworkRoutes(rules: rules)
        print("REAL flask/examples/tutorial: \(found.count) routes: \(found.map(\.qualifiedName))")
        #expect(found.count >= 8)

        // `render_template("blog/index.html")` in flaskr/blog.py leads to the template file.
        let blog = try String(contentsOf: directory.appending(path: "flaskr/blog.py"), encoding: .utf8)
        let literal = (blog as NSString).range(of: "blog/index.html")
        let template = await loaded.index.resolveFrameworkRelation(at: literal.location, in: "flaskr/blog.py", rules: rules, workspaceFiles: loaded.paths)
        guard case .resolved(let templateTarget)? = template else { Issue.record("template not followed: \(String(describing: template))"); return }
        print("REAL flask tutorial: render_template -> \(templateTarget.filePath)")
        #expect(templateTarget.filePath == "flaskr/templates/blog/index.html")

        // `url_for("blog.index")` in blog.py leads to the `index` handler in blog.py, and `url_for("auth.login")`
        // in auth.py leads to `login` in auth.py.
        for (file, literal, name) in [("flaskr/blog.py", "blog.index", "index"), ("flaskr/auth.py", "auth.login", "login")] {
            let source = try String(contentsOf: directory.appending(path: file), encoding: .utf8)
            let location = (source as NSString).range(of: "\"\(literal)\"").location + 1
            let handler = await loaded.index.resolveFrameworkRelation(at: location, in: file, rules: rules, workspaceFiles: loaded.paths)
            guard case .resolved(let target)? = handler else { Issue.record("\(literal) not followed: \(String(describing: handler))"); continue }
            print("REAL flask tutorial: url_for(\"\(literal)\") -> \(target.filePath):\(target.line) \(target.title)")
            #expect(target.title == name && target.filePath == file)
        }
    }

    @Test("Finds the routes in FastAPI's example apps")
    func fastapiExamples() async throws {
        let found = try await routes("fastapi", "docs_src")
        #expect(found.count > 100)
    }

    @Test("Resolves SQLAlchemy relationship strings in SQLAlchemy's own examples")
    func sqlalchemyExamples() async throws {
        let loaded = try await load("sqlalchemy", subfolder: "examples")
        let rules = FrameworkRuleEngine.builtInPacks.flatMap(\.relations)
        var followed = 0, resolved = 0
        for path in loaded.paths where path.hasSuffix(".py") {
            guard let snapshot = await loaded.index.snapshot(for: path), let text = try? String(
                contentsOf: root.appending(path: "sqlalchemy/examples").appending(path: path), encoding: .utf8) else { continue }
            for site in snapshot.python?.callSites ?? [] where site.callee.hasSuffix("relationship") {
                guard let argument = site.arguments.first(where: { $0.kind == .string }) else { continue }
                _ = text
                followed += 1
                let outcome = await loaded.index.resolveFrameworkRelation(at: argument.range.offset + 1, in: path, rules: rules, workspaceFiles: loaded.paths)
                if case .resolved? = outcome { resolved += 1 }
            }
        }
        print("REAL sqlalchemy/examples: \(followed) relationship strings followed, \(resolved) resolved to one class")
        #expect(followed > 5)
        #expect(resolved > 0)
    }
}


extension PythonRealProjectsTests {
    @Test("A real Flask application: its routes, a template, a dependency jump and a standard-library jump",
          .enabled(if: ProcessInfo.processInfo.environment["PYTHON_LIVE_TESTS"] == "1"))
    func microblog() async throws {
        let directory = root.appending(path: "microblog")
        let loaded = try await load("microblog")
        var summary = PythonProjectSummary()
        let requirements = try String(contentsOf: directory.appending(path: "requirements.txt"), encoding: .utf8)
        summary.requirementsFiles.append(PythonProjectParsers.parseRequirements(requirements, filePath: "requirements.txt"))
        let rules = FrameworkRuleEngine.builtInPacks.flatMap(\.relations)

        let routes = await loaded.index.frameworkRoutes(rules: rules)
        print("REAL microblog: \(loaded.pythonFiles) py files, \(routes.count) routes, e.g. \(routes.prefix(3).map(\.qualifiedName))")
        #expect(routes.count >= 15)

        let file = "app/main/routes.py"
        let source = try String(contentsOf: directory.appending(path: file), encoding: .utf8)
        let ns = source as NSString
        let template = await loaded.index.resolveFrameworkRelation(
            at: ns.range(of: "'index.html'").location + 1, in: file, rules: rules, workspaceFiles: loaded.paths
        )
        guard case .resolved(let templateTarget)? = template else { Issue.record("template: \(String(describing: template))"); return }
        print("REAL microblog: render_template('index.html') -> \(templateTarget.filePath)")
        #expect(templateTarget.filePath.hasSuffix("templates/index.html"))

        // `render_template` leaves the workspace for Flask. The pinned Flask release is downloaded and opened.
        let call = ns.range(of: "render_template(").location
        let resolution = await loaded.index.resolveReference(at: call, in: file)
        #expect(resolution?.external?.dotted == "flask.render_template")
        let sources = PythonExternalSources(
            cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "microblog-\(UUID().uuidString)"),
            transport: URLSessionTransport()
        )
        for name in ["flask.render_template", "flask.url_for", "flask_babel.gettext", "sqlalchemy.orm.relationship", "os.path.join"] {
            let outcome = await sources.locate(ExternalSymbolReference(language: .python, dotted: name), fromFile: file, summary: summary)
            switch outcome {
            case .found(let location):
                let text = try String(contentsOf: location.fileURL, encoding: .utf8)
                let line = (text as NSString).substring(with: (text as NSString).lineRange(for: NSRange(location: location.offset, length: 0)))
                print("REAL microblog: \(name) -> \(location.packageName) \(location.version) (\(location.license)) \(location.kind.rawValue): \(line.trimmingCharacters(in: .whitespacesAndNewlines))")
            case .unavailable(let reason):
                print("REAL microblog: \(name) -> unavailable (\(reason.cause.rawValue)): \(reason.reason)")
            }
        }
    }
}

final class CompletionFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}
