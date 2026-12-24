import Foundation
import Testing
@testable import ReaderIntelligence

@Suite("PythonProject")
struct PythonProjectTests {
    @Test("Reads TOML tables, arrays of tables, inline tables, multiline strings and dotted keys")
    func toml() {
        let document = TOMLDocument.parse("""
        # header comment
        title = "x \\"quoted\\" \\u00e9"
        literal = 'C:\\path'
        flag = true
        count = 3
        when = 1979-05-27T07:32:00Z
        list = [
          "a", # inline comment
          "b",
        ]
        a.b.c = 1

        [table]
        inline = { x = 1, nested = { y = "z" } }
        text = \"\"\"
        line one
        line two\"\"\"

        [[items]]
        name = "first"

        [[items]]
        name = "second"
        [items.extra]
        deep = "yes"
        """)
        let root = TOMLValue.table(document)
        #expect(root["title"]?.stringValue == "x \"quoted\" é")
        #expect(root["literal"]?.stringValue == "C:\\path")
        #expect(root["flag"] == .bool(true))
        #expect(root["count"] == .number("3"))
        #expect(root["when"] == .datetime("1979-05-27T07:32:00Z"))
        #expect(root["list"]?.arrayValue?.compactMap(\.stringValue) == ["a", "b"])
        #expect(root[path: "a", "b", "c"] == .number("1"))
        #expect(root[path: "table", "inline", "nested", "y"]?.stringValue == "z")
        #expect(root[path: "table", "text"]?.stringValue == "line one\nline two")
        let items = root["items"]?.arrayValue
        #expect(items?.count == 2)
        #expect(items?[0]["name"]?.stringValue == "first")
        #expect(items?[1][path: "extra", "deep"]?.stringValue == "yes")
    }

    @Test("Recovers from malformed TOML and keeps what it could read")
    func malformedTOML() {
        let document = TOMLDocument.parse("""
        good = 1
        broken line without equals
        = nothing
        [unterminated
        after = "still here"
        """)
        #expect(document["good"] == .number("1"))
        #expect(TOMLValue.table(document)["after"]?.stringValue == "still here" || document["after"] == nil)
    }

    private let sample = """
    [build-system]
    requires = ["hatchling"]
    build-backend = "hatchling.build"

    [project]
    name = "My_App"
    version = "1.2.0"
    requires-python = ">=3.11"
    dependencies = [
      "requests==2.31.0",
      "Django>=4.2,<5",
      "uvicorn[standard]>=0.30 ; python_version >= '3.9'",
      "tool @ git+https://example.com/tool.git",
    ]

    [project.optional-dependencies]
    docs = ["mkdocs==1.6.0"]

    [project.scripts]
    myapp = "my_app.cli:main"
    other = "my_app.cli:Runner.start [extra]"

    [dependency-groups]
    test = ["pytest==8.0.0", {include-group = "docs"}]

    [tool.uv]
    dev-dependencies = ["ruff==0.5.0"]

    [tool.uv.workspace]
    members = ["packages/*"]

    [tool.hatch.build.targets.wheel]
    packages = ["src/my_app"]

    [tool.pytest.ini_options]
    pythonpath = ["src", "."]
    """

    @Test("Lists nested without end do not use up the stack", arguments: [("[", "]"), ("{ a = ", " }")])
    func endlessTOML(open: String, close: String) {
        let nested = String(repeating: open, count: 5_000) + "1" + String(repeating: close, count: 5_000)
        #expect(TOMLDocument.parse("[package]\nname = \"a\"\nnested = \(nested)")["package"]?["name"]?.stringValue == "a")
    }

    @Test("Reads PEP 621 metadata, groups, scripts, build backend and source roots")
    func pyproject() {
        let info = PythonProjectParsers.parsePyproject(sample, filePath: "backend/pyproject.toml")
        #expect(info.name == "My_App")
        #expect(info.version == "1.2.0")
        #expect(info.requiresPython == ">=3.11")
        #expect(info.buildBackend == "hatchling.build")
        #expect(info.manager == .uv)
        #expect(info.workspaceMembers == ["packages/*"])

        let requests = info.dependencies.first { $0.name == "requests" }
        #expect(requests?.pinnedVersion == "2.31.0")
        #expect(info.dependencies.first { $0.name == "django" }?.pinnedVersion == nil)
        #expect(info.dependencies.first { $0.name == "django" }?.specifier == ">=4.2,<5")
        let uvicorn = info.dependencies.first { $0.name == "uvicorn" }
        #expect(uvicorn?.extras == ["standard"])
        #expect(uvicorn?.marker == "python_version >= '3.9'")
        #expect(info.dependencies.first { $0.name == "tool" }?.source == "git+https://example.com/tool.git")
        #expect(info.dependencies.first { $0.name == "mkdocs" }?.group == "optional:docs")
        #expect(info.dependencies.first { $0.name == "pytest" }?.group == "group:test")
        #expect(info.dependencies.first { $0.name == "ruff" }?.group == "dev")

        #expect(info.entryPoints.map(\.name) == ["myapp", "other"])
        #expect(info.entryPoints[0].module == "my_app.cli" && info.entryPoints[0].attribute == "main")
        #expect(info.entryPoints[1].attribute == "Runner.start")

        #expect(info.sourceRoots.contains("backend/src"))
        #expect(info.sourceRoots.contains("backend"))
    }

    @Test("Reads Poetry dependencies, groups and exact pins")
    func poetry() {
        let info = PythonProjectParsers.parsePyproject("""
        [tool.poetry]
        name = "svc"
        version = "0.1.0"
        packages = [{ include = "svc", from = "lib" }]

        [tool.poetry.dependencies]
        python = "^3.10"
        flask = "^3.0"
        sqlalchemy = { version = "2.0.30", extras = ["asyncio"] }
        internal = { git = "https://example.com/internal.git" }

        [tool.poetry.group.dev.dependencies]
        pytest = "8.2.0"

        [tool.poetry.scripts]
        svc = "svc.main:run"
        """, filePath: "pyproject.toml")
        #expect(info.manager == .poetry)
        #expect(info.requiresPython == "^3.10")
        #expect(info.dependencies.contains { $0.name == "python" } == false)
        #expect(info.dependencies.first { $0.name == "flask" }?.pinnedVersion == nil)
        #expect(info.dependencies.first { $0.name == "sqlalchemy" }?.pinnedVersion == "2.0.30")
        #expect(info.dependencies.first { $0.name == "sqlalchemy" }?.extras == ["asyncio"])
        #expect(info.dependencies.first { $0.name == "internal" }?.source == "https://example.com/internal.git")
        #expect(info.dependencies.first { $0.name == "pytest" }?.group == "group:dev")
        #expect(info.entryPoints.first?.target == "svc.main:run")
        #expect(info.sourceRoots == ["lib"])
    }

    @Test("Reads requirements files with includes, constraints, hashes, markers and continuations")
    func requirements() {
        let file = PythonProjectParsers.parseRequirements("""
        # comment
        -r base.txt
        -c ../constraints.txt
        --index-url https://example.com/simple
        requests==2.31.0 \\
            --hash=sha256:abc
        Flask>=3 ; sys_platform == "linux"  # trailing
        numpy
        -e .
        git+https://example.com/x.git#egg=x
        """, filePath: "reqs/dev.txt")
        #expect(file.includes == ["reqs/base.txt"])
        #expect(file.constraints == ["constraints.txt"])
        #expect(file.requirements.map(\.name) == ["requests", "flask", "numpy", "x"])
        #expect(file.requirements.last?.source == "git+https://example.com/x.git")
        #expect(file.requirements[0].pinnedVersion == "2.31.0")
        #expect(file.requirements[1].marker == "sys_platform == \"linux\"")
        #expect(file.requirements[2].pinnedVersion == nil)
    }

    @Test("Reads uv.lock and poetry.lock packages and their sources")
    func lockFiles() {
        let uv = PythonProjectParsers.parseLockFile("""
        version = 1
        [[package]]
        name = "requests"
        version = "2.31.0"
        source = { registry = "https://pypi.org/simple" }

        [[package]]
        name = "My_App"
        version = "1.2.0"
        source = { editable = "." }

        [[package]]
        name = "tool"
        version = "0.1"
        source = { git = "https://example.com/tool.git" }
        """, filePath: "uv.lock")
        #expect(uv.map(\.name) == ["requests", "my-app", "tool"])
        #expect(uv.map(\.source) == [.registry, .path, .git])

        let poetry = PythonProjectParsers.parseLockFile("""
        [[package]]
        name = "Flask"
        version = "3.0.3"

        [[package]]
        name = "local"
        version = "1.0"
        [package.source]
        type = "directory"
        url = "../local"
        """, filePath: "poetry.lock")
        #expect(poetry.map(\.name) == ["flask", "local"])
        #expect(poetry.map(\.source) == [.registry, .path])
    }

    @Test("Normalises distribution names as PEP 503 does")
    func normalisation() {
        #expect(PythonPackageName.normalize("Django_REST.framework") == "django-rest-framework")
        #expect(PythonPackageName.normalize("zope..interface") == "zope-interface")
        #expect(PythonPackageName.normalize("_leading") == "leading")
    }

    @Test("Prefers lock files, then requirement pins, then manifest pins, nearest directory first")
    func pins() {
        let summary = PythonProjectSummary(
            projects: [
                PythonProjectInfo(filePath: "svc/pyproject.toml", dependencies: [
                    PythonDependency(name: "click", specifier: "==8.0.0", pinnedVersion: "8.0.0"),
                    PythonDependency(name: "rich", specifier: ">=13"),
                ]),
            ],
            requirementsFiles: [
                PythonRequirementsFile(filePath: "svc/requirements.txt", requirements: [
                    PythonDependency(name: "requests", specifier: "==2.0.0", pinnedVersion: "2.0.0"),
                ]),
            ],
            lockedPackages: [
                PythonLockedPackage(name: "requests", version: "2.31.0", source: .registry, lockFile: "svc/uv.lock"),
                PythonLockedPackage(name: "flask", version: "3.0.0", source: .registry, lockFile: "web/uv.lock"),
                PythonLockedPackage(name: "flask", version: "2.0.0", source: .registry, lockFile: "api/uv.lock"),
                PythonLockedPackage(name: "local", version: "1", source: .path, lockFile: "svc/uv.lock"),
            ]
        )
        #expect(summary.pin(for: "Requests", forFile: "svc/app/main.py") == .pinned(version: "2.31.0", origin: "svc/uv.lock"))
        #expect(summary.pin(for: "click", forFile: "svc/app/main.py") == .pinned(version: "8.0.0", origin: "svc/pyproject.toml"))
        #expect(summary.pin(for: "rich", forFile: "svc/app/main.py") == .notPinned)
        // Same distribution fixed differently by two projects: the nearer one wins for its own files.
        #expect(summary.pin(for: "flask", forFile: "web/app.py") == .pinned(version: "3.0.0", origin: "web/uv.lock"))
        // A file outside both projects gets the conflict, not a guess.
        #expect(summary.pin(for: "flask", forFile: "scripts/run.py") == .conflicting(["2.0.0", "3.0.0"]))
        // A path dependency is not a registry pin.
        #expect(summary.pin(for: "local", forFile: "svc/app/main.py") == .notPinned)
        #expect(summary.declares("flask"))
        #expect(summary.declares("nothing") == false)
    }

    @Test("States the Python version only when the project does")
    func pythonVersion() {
        let summary = PythonProjectSummary(
            projects: [PythonProjectInfo(filePath: "svc/pyproject.toml", requiresPython: ">=3.11")],
            pythonVersionFiles: ["api/.python-version": "3.12.4"]
        )
        #expect(summary.statedPythonVersion(forFile: "svc/app.py") == ">=3.11")
        #expect(summary.statedPythonVersion(forFile: "api/app.py") == "3.12.4")
        #expect(summary.statedPythonVersion(forFile: "other/app.py") == nil)
        #expect(PythonProjectParsers.parsePythonVersionFile("# pinned\n3.12.4\n3.11\n") == "3.12.4")
    }

    @Test("Adds project directories and a populated src directory as import roots")
    func importRoots() {
        let summary = PythonProjectSummary(projects: [
            PythonProjectInfo(filePath: "backend/pyproject.toml", sourceRoots: ["backend/lib2"]),
        ])
        let roots = summary.importRoots(workspacePaths: ["backend/src/app/__init__.py", "docs/readme.md"])
        #expect(roots.contains("backend"))
        #expect(roots.contains("backend/src"))
        #expect(roots.contains("backend/lib2"))
        #expect(roots.contains(""))
    }

    @Test("Finds requirement files by name and registers project files")
    func fileKinds() {
        #expect(PythonProjectParsers.isRequirementsFile(path: "requirements.txt"))
        #expect(PythonProjectParsers.isRequirementsFile(path: "reqs/requirements-dev.txt"))
        #expect(PythonProjectParsers.isRequirementsFile(path: "requirements/base.txt"))
        #expect(PythonProjectParsers.isRequirementsFile(path: "notes.txt") == false)
        let registry = LanguageRegistry.builtIn
        #expect(registry.descriptor(forPath: "pyproject.toml")?.id == .toml)
        #expect(registry.descriptor(forPath: "uv.lock")?.id == .lockfile)
        #expect(registry.descriptor(forPath: "requirements.txt")?.id == .requirements)
        #expect(registry.descriptor(forPath: ".python-version")?.id == .pythonVersion)
        #expect(registry.descriptor(forPath: "setup.cfg")?.id == .ini)
    }

    @Test("Highlights TOML, requirements and INI files")
    func highlighting() {
        let toml = "# c\n[tool.poetry]\nname = \"x\"\ncount = 3\nflag = true\n"
        let spans = LanguageRegistry.builtIn.highlight(toml, as: .toml)
        func role(_ snippet: String) -> [SyntaxRole] {
            let range = (toml as NSString).range(of: snippet)
            return spans.filter { $0.offset == range.location && $0.length == range.length }.map(\.role)
        }
        #expect(role("# c") == [.comment])
        #expect(role("[tool.poetry]") == [.directive])
        #expect(role("name") == [.identifier])
        #expect(role("\"x\"") == [.string])
        #expect(role("3") == [.number])
        #expect(role("true") == [.keyword])

        let requirements = ConfigHighlighter.highlight("# c\n-r base.txt\nrequests==2.0\n", as: .requirements)
        #expect(requirements.map(\.role) == [.comment, .directive, .identifier])
        let ini = ConfigHighlighter.highlight("; c\n[metadata]\nname = x\n", as: .ini)
        #expect(ini.map(\.role) == [.comment, .directive, .identifier])
    }

    @Test("Parses every truncation of a manifest without crashing")
    func truncationSweep() {
        let utf16 = Array(sample.utf16)
        for cut in stride(from: 0, through: utf16.count, by: 3) {
            let piece = String(decoding: utf16[0..<cut], as: UTF16.self)
            _ = PythonProjectParsers.parsePyproject(piece, filePath: "pyproject.toml")
            _ = ConfigHighlighter.highlight(piece, as: .toml)
            _ = PythonProjectParsers.parseRequirements(piece, filePath: "r.txt")
        }
    }

    @Test("Resolves an entry point to its function and reports a missing one")
    func entryPoints() async {
        let index = WorkspaceIndex()
        let provider = PythonLanguageProvider()
        let source = "def main(): ...\nclass Runner:\n    def start(self): ...\n"
        await index.insert(provider.index(source: source, path: "my_app/cli.py", contentHash: "1"))
        await index.insert(provider.index(source: "", path: "my_app/__init__.py", contentHash: "2"))
        let main = await resolve("my_app.cli:main", in: index)
        guard case .resolved(let target) = main.outcome else { Issue.record("not resolved: \(main.outcome)"); return }
        #expect(target.filePath == "my_app/cli.py" && target.title == "main")
        let start = await resolve("my_app.cli:Runner.start", in: index)
        guard case .resolved(let method) = start.outcome else { Issue.record("not resolved"); return }
        #expect(method.title == "start")
        let missing = await resolve("my_app.cli:gone", in: index)
        guard case .unresolved = missing.outcome else { Issue.record("expected unresolved"); return }
    }

    private func resolve(_ target: String, in index: WorkspaceIndex) async -> ReferenceResolution {
        let entry = PythonEntryPoint(name: "tool", target: target, kind: "console")
        return await index.pythonResolver.resolveObject(
            module: entry.module, attribute: entry.attribute, from: "pyproject.toml"
        )
    }
}
