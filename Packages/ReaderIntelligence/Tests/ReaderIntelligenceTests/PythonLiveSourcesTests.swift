import Foundation
import Testing
@testable import ReaderIntelligence

/// Talks to github.com and pypi.org. Skipped unless `PYTHON_LIVE_TESTS=1`, so CI stays offline.
struct URLSessionTransport: PythonSourceTransport {
    func get(_ url: URL, maxBytes: Int) async throws -> PythonSourceResponse {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)
        guard data.count <= maxBytes else { throw ArchiveError.tooLarge }
        return PythonSourceResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
    }
}

@Suite("PythonLiveSources", .enabled(if: ProcessInfo.processInfo.environment["PYTHON_LIVE_TESTS"] == "1"))
struct PythonLiveSourcesTests {
    private func sources() -> PythonExternalSources {
        PythonExternalSources(
            cacheDirectory: FileManager.default.temporaryDirectory.appending(path: "python-live-\(UUID().uuidString)"),
            transport: URLSessionTransport()
        )
    }

    private func summary(pins: [(String, String)] = [], requiresPython: String? = ">=3.11") -> PythonProjectSummary {
        PythonProjectSummary(
            projects: [PythonProjectInfo(
                filePath: "pyproject.toml", requiresPython: requiresPython,
                dependencies: pins.map { PythonDependency(name: $0.0, specifier: "==\($0.1)", pinnedVersion: $0.1) }
            )],
            requirementsFiles: [PythonRequirementsFile(
                filePath: "requirements.txt",
                requirements: pins.map { PythonDependency(name: $0.0, specifier: "==\($0.1)", pinnedVersion: $0.1) }
            )]
        )
    }

    private func show(_ outcome: PythonExternalOutcome, _ label: String) throws -> PythonExternalLocation? {
        switch outcome {
        case .found(let location):
            let text = try String(contentsOf: location.fileURL, encoding: .utf8)
            let ns = text as NSString
            let line = ns.substring(with: ns.lineRange(for: NSRange(location: location.offset, length: 0)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            print("LIVE \(label) -> \(location.kind.rawValue) \(location.packageName) \(location.version) \(location.license) line \(location.line): \(line)  note=\(location.note ?? "-")")
            return location
        case .unavailable(let reason):
            print("LIVE \(label) -> UNAVAILABLE \(reason.cause.rawValue): \(reason.reason)")
            return nil
        }
    }

    @Test("Standard library and builtins from the real pinned sources")
    func standardLibrary() async throws {
        let live = sources()
        let context = summary()
        for name in ["os.path.join", "json.loads", "builtins.len", "typing.Optional", "collections.OrderedDict", "pathlib.Path.read_text", "sys.argv", "asyncio.run", "re.compile", "dataclasses.dataclass"] {
            let outcome = await live.locate(ExternalSymbolReference(language: .python, dotted: name), fromFile: "app.py", summary: context)
            #expect(try show(outcome, name) != nil, "\(name)")
        }
    }

    @Test("Pinned dependencies from the real PyPI")
    func dependencies() async throws {
        let live = sources()
        let context = summary(pins: [("requests", "2.31.0"), ("flask", "3.0.3"), ("click", "8.1.7")])
        for name in ["requests.get", "requests.Session.get", "flask.Flask.route", "click.command", "requests.exceptions.HTTPError"] {
            let outcome = await live.locate(ExternalSymbolReference(language: .python, dotted: name), fromFile: "app.py", summary: context)
            #expect(try show(outcome, name) != nil, "\(name)")
        }
    }
}
