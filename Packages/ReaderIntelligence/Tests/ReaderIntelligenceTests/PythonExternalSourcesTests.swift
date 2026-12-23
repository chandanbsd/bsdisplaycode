import CryptoKit
import Foundation
import Testing
@testable import ReaderIntelligence

/// Serves fixtures by URL, records what was asked for, and can be switched offline.
final class FakeTransport: PythonSourceTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String: PythonSourceResponse] = [:]
    private var requested: [String] = []
    private var offline = false

    func serve(_ url: String, _ body: Data, status: Int = 200) {
        lock.lock(); defer { lock.unlock() }
        responses[url] = PythonSourceResponse(status: status, data: body)
    }

    func serve(_ url: String, text: String) { serve(url, Data(text.utf8)) }

    func goOffline() { lock.lock(); offline = true; lock.unlock() }

    var requests: [String] { lock.lock(); defer { lock.unlock() }; return requested }

    func get(_ url: URL, maxBytes: Int) async throws -> PythonSourceResponse {
        let result: PythonSourceResponse? = lock.withLock {
            requested.append(url.absoluteString)
            if offline { return nil }
            return responses[url.absoluteString] ?? PythonSourceResponse(status: 404, data: Data())
        }
        guard let result else { throw URLError(.notConnectedToInternet) }
        return result
    }
}

enum Fixtures {
    static let wheel = Data(base64Encoded: "UEsDBBQAAAAIAHyfll3cem5tLAAAACoAAAAQAAAAZGVtby9fX2luaXRfXy5weUsrys9V0EvOL0pVyMwtyC8qUSgqzeOKjy9LLSrOzM+Lj1ewVVAy1DNQ4gIAUEsDBBQAAAAIAHyfll2hYEUeYQAAAH4AAAAMAAAAZGVtby9jb3JlLnB5y8wtyC8qUcgqzs/j4kpJTVMoKs3TqNC04lIAAiUlpaDSPIXMEj0gCyxSlFpSWpQHVq6XUppbUAxUy8WVnJNYXKzgnJOZmlcC0QkyKT21RKM4NSdNR6G0KAdqIpIZQEEuAFBLAwQUAAAACAB8n5ZdAAAAAAIAAAAAAAAADQAAAGRlbW8vcHkudHlwZWQDAFBLAwQUAAAACAB8n5Zde5x3tAoAAAAIAAAADwAAAGRlbW8vX25hdGl2ZS5zb2NgTMrMSyyqBABQSwMEFAAAAAgAfJ+WXbPaXEE/AAAARgAAABsAAABkZW1vLTEuMC5kaXN0LWluZm8vTUVUQURBVEHzTS1JTEksSdQNSy0qzszPs1Iw0jPk8kvMTbVSSEnNzeeCixvqGXD5ZCan5hUDpXw9Q7i4nPJTKhVKUitKuABQSwMEFAAAAAAAAAAhAJjpjzwQAAAAEAAAAAoAAAAuLi9ldmlsLnB5cHJpbnQoImVzY2FwZSIpClBLAwQUAAAAAAAAACEAR2kygA0AAAANAAAABwAAAC9hYnMucHlwcmludCgiYWJzIikKUEsDBBQAAAAAAHyfll0GobNzCwAAAAsAAAAOAAAAZGVtby9zdG9yZWQucHlTVE9SRUQgPSAxClBLAQIUAxQAAAAIAHyfll3cem5tLAAAACoAAAAQAAAAAAAAAAAAAACAAQAAAABkZW1vL19faW5pdF9fLnB5UEsBAhQDFAAAAAgAfJ+WXaFgRR5hAAAAfgAAAAwAAAAAAAAAAAAAAIABWgAAAGRlbW8vY29yZS5weVBLAQIUAxQAAAAIAHyfll0AAAAAAgAAAAAAAAANAAAAAAAAAAAAAACAAeUAAABkZW1vL3B5LnR5cGVkUEsBAhQDFAAAAAgAfJ+WXXucd7QKAAAACAAAAA8AAAAAAAAAAAAAAIABEgEAAGRlbW8vX25hdGl2ZS5zb1BLAQIUAxQAAAAIAHyfll2z2lxBPwAAAEYAAAAbAAAAAAAAAAAAAACAAUkBAABkZW1vLTEuMC5kaXN0LWluZm8vTUVUQURBVEFQSwECFAMUAAAAAAAAACEAmOmPPBAAAAAQAAAACgAAAAAAAAAAAAAAgAHBAQAALi4vZXZpbC5weVBLAQIUAxQAAAAAAAAAIQBHaTKADQAAAA0AAAAHAAAAAAAAAAAAAACAAfkBAAAvYWJzLnB5UEsBAhQDFAAAAAAAfJ+WXQahs3MLAAAACwAAAA4AAAAAAAAAAAAAAIABKwIAAGRlbW8vc3RvcmVkLnB5UEsFBgAAAAAIAAgA4gEAAGICAAAAAA==")!
    static let sdist = Data(base64Encoded: "H4sIAA0dK2sC/+3Xy0rEMAAF0Kz9ivyAeU2suCg4YNHF+EDUbQiToAPTaUlbqH9vnIWPig9wGsTes2jabLIIN7dxvqz2JRO8CUvu4gc3ZrVZtcaw+pHshogyrbdjNByFkOr1/XlezoRQhAqSQNe0NsTlyTTdzRe3Bc2p3CMwQYwzfnxl+zNvnQ/jrPFJ7l8yP3t7FmzzL5TICO2R/9HJI0Vr2z7k7kMROO/rv/dYV5t7U1auW/vYUDi1finFtn/f//p9/tXhgcrQ/yksLi9OY/3fhM4jS1PO/3UxPzkvWOnG6f8v8x/LftD/WgvkP4UQ//tKjxxMPv+Mcd8sbe13d+//ef4H/S+lilPIfwJ9jps/AAAAAAAAAAAAwH/0BJ6+K4MAKAAA")!

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func release(
        files: [(name: String, type: String, url: String, data: Data)], license: String? = nil, sha: String? = nil
    ) -> Data {
        let urls = files.map { file -> [String: Any] in
            [
                "filename": file.name, "packagetype": file.type, "url": file.url, "size": file.data.count,
                "digests": ["sha256": sha ?? sha256(file.data)],
            ]
        }
        var info: [String: Any] = ["classifiers": []]
        if let license { info["license_expression"] = license }
        return try! JSONSerialization.data(withJSONObject: ["info": info, "urls": urls])
    }

    static let minor311 = PythonSourcePins.cpython.first { $0.minor == "3.11" }!
    static func cpython(_ path: String, ref: String = minor311.commit) -> String {
        "https://raw.githubusercontent.com/python/cpython/\(ref)/\(path)"
    }
    static func typeshed(_ path: String) -> String {
        "https://raw.githubusercontent.com/python/typeshed/\(PythonSourcePins.typeshedCommit)/\(path)"
    }
}

@Suite("PythonArchives")
struct PythonArchiveTests {
    @Test("Reads stored and deflated wheel entries and drops names that could escape the directory")
    func zip() throws {
        let archive = try ZipArchive(data: Fixtures.wheel)
        let paths = Set(archive.members.map(\.path))
        #expect(paths.contains("demo/__init__.py"))
        #expect(paths.contains("demo/core.py"))
        #expect(paths.contains("demo/stored.py"))
        #expect(paths.contains("../evil.py") == false)
        #expect(paths.contains("/abs.py") == false)
        let core = try archive.read(archive.members.first { $0.path == "demo/core.py" }!)
        #expect(String(decoding: core, as: UTF8.self).contains("def run(x):"))
        let stored = try archive.read(archive.members.first { $0.path == "demo/stored.py" }!)
        #expect(String(decoding: stored, as: UTF8.self) == "STORED = 1\n")
    }

    @Test("Rejects a damaged ZIP and enforces entry size limits")
    func zipLimits() throws {
        #expect(throws: ArchiveError.self) { try ZipArchive(data: Data("not a zip".utf8)) }
        #expect(throws: ArchiveError.self) { try ZipArchive(data: Data(repeating: 0, count: 100)) }
        let small = ArchiveLimits(maxEntrySize: 10, maxTotalSize: 1_000, maxEntries: 100)
        let archive = try ZipArchive(data: Fixtures.wheel, limits: small)
        let core = archive.members.first { $0.path == "demo/core.py" }!
        #expect(throws: ArchiveError.tooLarge) { try archive.read(core) }
        let truncated = Fixtures.wheel.prefix(Fixtures.wheel.count / 2)
        #expect(throws: ArchiveError.self) { try ZipArchive(data: Data(truncated)) }
    }

    @Test("Reads an sdist with pax long names, filters files and drops traversal names")
    func tarGz() throws {
        let entries = try TarGzArchive.extract(Fixtures.sdist) { path, _ in path.hasSuffix(".py") }
        let paths = entries.map(\.path)
        #expect(paths.contains("demo-1.0/src/demo/__init__.py"))
        #expect(paths.contains { $0.hasSuffix("long_module.py") && $0.count > 100 })
        #expect(paths.contains { $0.contains("..") } == false)
        #expect(paths.contains("demo-1.0/README.md") == false)
        #expect(String(decoding: entries.first { $0.path.hasSuffix("__init__.py") }!.data, as: UTF8.self) == "VALUE = 1\n")
    }

    @Test("Rejects data that is not gzip and stops a decompression bomb")
    func gzipLimits() throws {
        #expect(throws: ArchiveError.self) { try TarGzArchive.extract(Data("plain text".utf8)) { _, _ in true } }
        let tiny = ArchiveLimits(maxEntrySize: 100, maxTotalSize: 600, maxEntries: 100)
        #expect(throws: ArchiveError.tooLarge) { try TarGzArchive.extract(Fixtures.sdist, limits: tiny) { _, _ in true } }
    }
}

@Suite("PythonVersionSelection")
struct PythonVersionSelectionTests {
    @Test("Opens the exact release a project names, by tag")
    func exact() {
        #expect(PythonVersionSelection.select(from: "3.12.4") == .source(ref: "v3.12.4", version: "3.12.4", note: nil))
        #expect(PythonVersionSelection.select(from: "==3.11.9") == .source(ref: "v3.11.9", version: "3.11.9", note: nil))
        #expect(PythonVersionSelection.select(from: "cpython-3.13.1") == .source(ref: "v3.13.1", version: "3.13.1", note: nil))
    }

    @Test("Opens the pinned release of a minor series or of a range's lowest series, and says why")
    func seriesAndRanges() {
        let release = PythonSourcePins.cpython.first { $0.minor == "3.11" }!
        for stated in ["3.11", "3.11.*", "==3.11.*", ">=3.11", ">=3.11,<3.13", "~=3.11", "^3.11"] {
            guard case .source(let ref, let version, let note) = PythonVersionSelection.select(from: stated) else {
                Issue.record("\(stated) was not selected")
                continue
            }
            #expect(ref == release.commit, "\(stated)")
            #expect(version == String(release.tag.dropFirst()))
            #expect(note?.contains(stated) == true)
        }
    }

    @Test("Never guesses when the project states nothing usable")
    func unavailable() {
        for stated in [nil, "", "  ", "3", "system", "pypy3.10", ">3.10", "3.99", "==3.99.1"] as [String?] {
            guard case .unavailable = PythonVersionSelection.select(from: stated) else {
                Issue.record("\(String(describing: stated)) should be unavailable")
                continue
            }
        }
    }

    @Test("Maps import names to distributions, including well-known differences")
    func distributions() {
        #expect(PythonDistributionNames.candidates(forImport: "requests.sessions") == ["requests"])
        #expect(PythonDistributionNames.candidates(forImport: "yaml").first == "pyyaml")
        #expect(PythonDistributionNames.candidates(forImport: "PIL.Image").first == "pillow")
        #expect(PythonDistributionNames.candidates(forImport: "google.protobuf.message").first == "protobuf")
        #expect(PythonDistributionNames.candidates(forImport: "Flask_Cors").contains("flask-cors"))
        #expect(PythonStdlibModules.names.contains("os") && PythonStdlibModules.names.contains("typing"))
        #expect(PythonStdlibModules.names.contains("requests") == false)
    }
}

@Suite("PythonExternalSources")
struct PythonExternalSourcesTests {
    private func cacheDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "python-sources-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private func summary(requiresPython: String? = ">=3.11", pins: [(String, String)] = [], unpinned: [String] = []) -> PythonProjectSummary {
        var dependencies = pins.map { PythonDependency(name: $0.0, specifier: "==\($0.1)", pinnedVersion: $0.1) }
        dependencies += unpinned.map { PythonDependency(name: $0, specifier: ">=1") }
        return PythonProjectSummary(
            projects: [PythonProjectInfo(filePath: "pyproject.toml", requiresPython: requiresPython, dependencies: dependencies)],
            requirementsFiles: [PythonRequirementsFile(filePath: "requirements.txt", requirements: dependencies.filter { $0.pinnedVersion != nil })]
        )
    }

    private func external(_ dotted: String) -> ExternalSymbolReference {
        ExternalSymbolReference(language: .python, dotted: dotted)
    }

    private func serveStdlib(_ transport: FakeTransport) {
        transport.serve(Fixtures.cpython("Lib/os.py"), text: "import sys\nif 'posix' in sys.builtin_module_names:\n    import posixpath as path\n")
        transport.serve(Fixtures.cpython("Lib/posixpath.py"), text: "def join(a, *p):\n    return a\n")
        transport.serve(Fixtures.typeshed("stdlib/builtins.pyi"), text: "def len(obj, /) -> int: ...\nclass int: ...\n")
        transport.serve(Fixtures.typeshed("stdlib/os/path.pyi"), text: "from posixpath import join as join\n")
        transport.serve(Fixtures.typeshed("stdlib/posixpath.pyi"), text: "def join(a: str, *paths: str) -> str: ...\n")
        transport.serve(Fixtures.typeshed("stdlib/sys/__init__.pyi"), text: "argv: list[str]\n")
    }

    @Test("Follows os.path.join through a re-export into CPython source, fetching only what it needs")
    func standardLibrarySource() async throws {
        let transport = FakeTransport()
        serveStdlib(transport)
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        let outcome = await sources.locate(external("os.path.join"), fromFile: "app.py", summary: summary())
        guard case .found(let location) = outcome else { Issue.record("not found: \(outcome)"); return }
        #expect(location.kind == .source)
        #expect(location.packageName == "CPython")
        #expect(location.version == String(Fixtures.minor311.tag.dropFirst()))
        #expect(location.license == "PSF-2.0")
        #expect(location.fileURL.path.hasSuffix("Lib/posixpath.py"))
        #expect(location.note?.contains("lowest series") == true)
        let text = try String(contentsOf: location.fileURL, encoding: .utf8)
        let target = (text as NSString).range(of: "join")
        #expect(location.offset == target.location)
        // No stub, no builtins and no other module was requested.
        #expect(transport.requests.allSatisfy { $0.contains("/cpython/") })
        #expect(transport.requests.contains { $0.hasSuffix("Lib/os.py") })
        #expect(transport.requests.contains { $0.hasSuffix("Lib/posixpath.py") })
    }

    @Test("Opens a typeshed stub for builtins and for names CPython does not define in Python")
    func stubs() async throws {
        let transport = FakeTransport()
        serveStdlib(transport)
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        let builtin = await sources.locate(external("builtins.len"), fromFile: "app.py", summary: summary())
        guard case .found(let len) = builtin else { Issue.record("not found: \(builtin)"); return }
        #expect(len.kind == .interface && len.packageName == "typeshed")
        #expect(len.license == "Apache-2.0")
        #expect(len.version == String(PythonSourcePins.typeshedCommit.prefix(7)))
        #expect(len.fileURL.path.hasSuffix("stdlib/builtins.pyi"))
        // Builtins never touch CPython's tree.
        #expect(transport.requests.allSatisfy { $0.contains("/typeshed/") })

        let argv = await sources.locate(external("sys.argv"), fromFile: "app.py", summary: summary())
        guard case .found(let found) = argv else { Issue.record("not found: \(argv)"); return }
        #expect(found.kind == .interface)
        #expect(found.fileURL.path.hasSuffix("stdlib/sys/__init__.pyi"))
    }

    @Test("Says so, and opens only a stub, when the project states no Python version")
    func noPythonVersion() async {
        let transport = FakeTransport()
        serveStdlib(transport)
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        let outcome = await sources.locate(external("os.path.join"), fromFile: "app.py", summary: summary(requiresPython: nil))
        guard case .found(let location) = outcome else { Issue.record("not found: \(outcome)"); return }
        #expect(location.kind == .interface)
        #expect(location.note?.contains("states no Python version") == true)
        #expect(transport.requests.contains { $0.contains("/cpython/") } == false)

        let missing = await sources.locate(external("os.nothing"), fromFile: "app.py", summary: summary(requiresPython: nil))
        guard case .unavailable(let reason) = missing else { Issue.record("expected unavailable"); return }
        #expect(reason.cause == .noPythonVersion)
        #expect(reason.reason.contains("requires-python"))
    }

    @Test("Keeps downloaded standard-library files readable without a connection")
    func standardLibraryOffline() async {
        let transport = FakeTransport()
        serveStdlib(transport)
        let cache = cacheDirectory()
        let first = PythonExternalSources(cacheDirectory: cache, transport: transport)
        _ = await first.locate(external("os.path.join"), fromFile: "app.py", summary: summary())

        let offline = FakeTransport()
        offline.goOffline()
        let again = PythonExternalSources(cacheDirectory: cache, transport: offline)
        let outcome = await again.locate(external("os.path.join"), fromFile: "app.py", summary: summary())
        guard case .found = outcome else { Issue.record("not found offline: \(outcome)"); return }
        #expect(offline.requests.isEmpty)

        // A file that was never downloaded reports the connection, and does not pretend it does not exist.
        let other = await again.locate(external("json.dumps"), fromFile: "app.py", summary: summary())
        guard case .unavailable(let reason) = other else { Issue.record("expected unavailable"); return }
        #expect(reason.cause == .offline)
    }

    @Test("Downloads a pinned wheel, verifies it and opens the declaration, with the license shown")
    func dependencyFromWheel() async throws {
        let transport = FakeTransport()
        transport.serve("https://pypi.org/pypi/demo/1.0/json", Fixtures.release(files: [
            (name: "demo-1.0-py3-none-any.whl", type: "bdist_wheel", url: "https://files.example/demo-1.0-py3-none-any.whl", data: Fixtures.wheel),
            (name: "demo-1.0.tar.gz", type: "sdist", url: "https://files.example/demo-1.0.tar.gz", data: Fixtures.sdist),
        ]))
        transport.serve("https://files.example/demo-1.0-py3-none-any.whl", Fixtures.wheel)
        let cache = cacheDirectory()
        let sources = PythonExternalSources(cacheDirectory: cache, transport: transport)
        let context = summary(pins: [("demo", "1.0")])

        // `demo.run` is re-exported from `.core` by the package's `__init__`.
        let outcome = await sources.locate(external("demo.run"), fromFile: "app.py", summary: context)
        guard case .found(let location) = outcome else { Issue.record("not found: \(outcome)"); return }
        #expect(location.kind == .source)
        #expect(location.packageName == "demo" && location.version == "1.0" && location.license == "MIT")
        #expect(location.fileURL.path.hasSuffix("demo/core.py"))
        let text = try String(contentsOf: location.fileURL, encoding: .utf8)
        #expect(text.contains("def run(x):"))

        // Methods of classes in the package resolve too.
        let get = await sources.locate(external("demo.core.Client.get"), fromFile: "app.py", summary: context)
        guard case .found(let method) = get else { Issue.record("not found: \(get)"); return }
        #expect(method.line == 8)

        // Only Python files were unpacked, and nothing escaped the release directory.
        let release = cache.appending(path: "deps/demo/1.0")
        let unpacked = try FileManager.default.subpathsOfDirectory(atPath: release.path).filter { !$0.hasPrefix(".") }
        #expect(unpacked.contains("demo/core.py"))
        #expect(unpacked.contains { $0.hasSuffix(".so") } == false)
        #expect(unpacked.contains { $0.contains("evil") || $0.contains("abs.py") } == false)
        #expect(FileManager.default.fileExists(atPath: cache.deletingLastPathComponent().appending(path: "evil.py").path) == false)
        #expect(sources.isDownloadedSync(cache, "demo", "1.0"))
    }

    @Test("Reads a downloaded dependency again without the network, and downloads it only once")
    func dependencyOffline() async {
        let transport = FakeTransport()
        transport.serve("https://pypi.org/pypi/demo/1.0/json", Fixtures.release(files: [
            (name: "demo-1.0-py3-none-any.whl", type: "bdist_wheel", url: "https://files.example/w.whl", data: Fixtures.wheel),
        ]))
        transport.serve("https://files.example/w.whl", Fixtures.wheel)
        let cache = cacheDirectory()
        let context = summary(pins: [("demo", "1.0")])
        let first = PythonExternalSources(cacheDirectory: cache, transport: transport)
        async let a = first.locate(external("demo.core.run"), fromFile: "app.py", summary: context)
        async let b = first.locate(external("demo.core.Client"), fromFile: "app.py", summary: context)
        _ = await (a, b)
        #expect(transport.requests.filter { $0.hasSuffix(".whl") }.count == 1)

        let offline = FakeTransport()
        offline.goOffline()
        let reopened = PythonExternalSources(cacheDirectory: cache, transport: offline)
        let outcome = await reopened.locate(external("demo.core.run"), fromFile: "app.py", summary: context)
        guard case .found = outcome else { Issue.record("not found offline: \(outcome)"); return }
        #expect(offline.requests.isEmpty)
    }

    @Test("Opens a source distribution when a package has no wheel, from its src directory")
    func dependencyFromSdist() async {
        let transport = FakeTransport()
        transport.serve("https://pypi.org/pypi/demo/1.0/json", Fixtures.release(files: [
            (name: "demo-1.0.tar.gz", type: "sdist", url: "https://files.example/demo-1.0.tar.gz", data: Fixtures.sdist),
        ], license: "BSD-3-Clause"))
        transport.serve("https://files.example/demo-1.0.tar.gz", Fixtures.sdist)
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        let outcome = await sources.locate(external("demo.VALUE"), fromFile: "app.py", summary: summary(pins: [("demo", "1.0")]))
        guard case .found(let location) = outcome else { Issue.record("not found: \(outcome)"); return }
        #expect(location.license == "BSD-3-Clause")
        #expect(location.fileURL.path.hasSuffix("src/demo/__init__.py"))
    }

    @Test("Hands a name off to the dependency or the standard library the package imports it from")
    func handOff() async {
        let transport = FakeTransport()
        serveStdlib(transport)
        transport.serve(Fixtures.cpython("Lib/json/__init__.py"), text: "def dumps(obj):\n    return str(obj)\n")
        transport.serve("https://pypi.org/pypi/demo/1.0/json", Fixtures.release(files: [
            (name: "demo-1.0-py3-none-any.whl", type: "bdist_wheel", url: "https://files.example/w.whl", data: Fixtures.wheel),
        ]))
        transport.serve("https://files.example/w.whl", Fixtures.wheel)
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        // demo/core.py does `import json`.
        let outcome = await sources.locate(external("demo.core.json.dumps"), fromFile: "app.py", summary: summary(pins: [("demo", "1.0")]))
        guard case .found(let location) = outcome else { Issue.record("not found: \(outcome)"); return }
        #expect(location.packageName == "CPython")
        #expect(location.fileURL.path.hasSuffix("Lib/json/__init__.py"))
    }

    @Test("Loads star-import targets and submodules of an already loaded package on demand")
    func lazyModules() async {
        let transport = FakeTransport()
        // asyncio-style: the package re-exports `run` from a submodule through a relative star import.
        transport.serve(Fixtures.cpython("Lib/asyncio/__init__.py"), text: "from .base import *\nfrom .runners import *\n")
        transport.serve(Fixtures.cpython("Lib/asyncio/base.py"), text: "__all__ = ('Base',)\nclass Base: ...\n")
        transport.serve(Fixtures.cpython("Lib/asyncio/runners.py"), text: "__all__ = ('run',)\ndef run(main): ...\n")
        // xml-style: a package whose submodule is named by the caller and was never imported by the package.
        transport.serve(Fixtures.cpython("Lib/xml/__init__.py"), text: "__all__ = ['dom']\n")
        transport.serve(Fixtures.cpython("Lib/xml/etree/__init__.py"), text: "")
        transport.serve(Fixtures.cpython("Lib/xml/etree/ElementTree.py"), text: "class Element: ...\n")
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)

        let run = await sources.locate(external("asyncio.run"), fromFile: "app.py", summary: summary())
        guard case .found(let runLocation) = run else { Issue.record("not found: \(run)"); return }
        #expect(runLocation.fileURL.path.hasSuffix("Lib/asyncio/runners.py"))

        let element = await sources.locate(external("xml.etree.ElementTree.Element"), fromFile: "app.py", summary: summary())
        guard case .found(let elementLocation) = element else { Issue.record("not found: \(element)"); return }
        #expect(elementLocation.fileURL.path.hasSuffix("Lib/xml/etree/ElementTree.py"))

        // A name no star-import target exports is reported missing, not attributed to a module.
        let nothing = await sources.locate(external("asyncio.nothing"), fromFile: "app.py", summary: summary())
        guard case .unavailable(let reason) = nothing else { Issue.record("expected unavailable"); return }
        #expect(reason.cause == .notFound)
    }

    @Test("Remembers files a pinned source does not have, across sessions")
    func negativeCache() async {
        let transport = FakeTransport()
        serveStdlib(transport)
        let cache = cacheDirectory()
        let first = PythonExternalSources(cacheDirectory: cache, transport: transport)
        _ = await first.locate(external("os.path.join"), fromFile: "app.py", summary: summary())
        let firstCount = transport.requests.count
        #expect(firstCount > 2)

        let second = PythonExternalSources(cacheDirectory: cache, transport: transport)
        _ = await second.locate(external("os.path.join"), fromFile: "app.py", summary: summary())
        #expect(transport.requests.count == firstCount)
    }

    @Test("Opens nothing for a dependency that is not pinned, whose pins conflict, or that nothing declares")
    func refusals() async {
        let transport = FakeTransport()
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        let unpinned = await sources.locate(external("requests.get"), fromFile: "app.py", summary: summary(unpinned: ["requests"]))
        guard case .unavailable(let notPinned) = unpinned else { Issue.record("expected unavailable"); return }
        #expect(notPinned.cause == .notPinned)
        #expect(notPinned.reason.contains("not pinned"))

        let conflicting = PythonProjectSummary(
            requirementsFiles: [
                PythonRequirementsFile(filePath: "a/requirements.txt", requirements: [PythonDependency(name: "flask", specifier: "==2.0", pinnedVersion: "2.0")]),
                PythonRequirementsFile(filePath: "b/requirements.txt", requirements: [PythonDependency(name: "flask", specifier: "==3.0", pinnedVersion: "3.0")]),
            ]
        )
        let clash = await sources.locate(external("flask.Flask"), fromFile: "c/app.py", summary: conflicting)
        guard case .unavailable(let clashReason) = clash else { Issue.record("expected unavailable"); return }
        #expect(clashReason.cause == .conflictingPins)

        let unknown = await sources.locate(external("mystery.thing"), fromFile: "app.py", summary: summary())
        guard case .unavailable(let unknownReason) = unknown else { Issue.record("expected unavailable"); return }
        #expect(unknownReason.cause == .unknownModule)
        #expect(transport.requests.isEmpty)
    }

    @Test("Discards a download that does not match its published SHA-256 and reports a missing release")
    func integrityAndMissing() async {
        let transport = FakeTransport()
        transport.serve("https://pypi.org/pypi/demo/1.0/json", Fixtures.release(files: [
            (name: "demo-1.0-py3-none-any.whl", type: "bdist_wheel", url: "https://files.example/w.whl", data: Fixtures.wheel),
        ], sha: String(repeating: "0", count: 64)))
        transport.serve("https://files.example/w.whl", Fixtures.wheel)
        let cache = cacheDirectory()
        let sources = PythonExternalSources(cacheDirectory: cache, transport: transport)
        let bad = await sources.locate(external("demo.core.run"), fromFile: "app.py", summary: summary(pins: [("demo", "1.0")]))
        guard case .unavailable(let reason) = bad else { Issue.record("expected unavailable"); return }
        #expect(reason.cause == .integrity)
        #expect(FileManager.default.fileExists(atPath: cache.appending(path: "deps/demo/1.0").path) == false)

        let gone = await sources.locate(external("ghost.thing"), fromFile: "app.py", summary: summary(pins: [("ghost", "9.9")]))
        guard case .unavailable(let goneReason) = gone else { Issue.record("expected unavailable"); return }
        #expect(goneReason.cause == .notFound)
        #expect(goneReason.reason.contains("no release"))
    }

    @Test("Reports an unreachable network without losing what is cached")
    func downloadOffline() async {
        let transport = FakeTransport()
        transport.goOffline()
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        let outcome = await sources.locate(external("demo.core.run"), fromFile: "app.py", summary: summary(pins: [("demo", "1.0")]))
        guard case .unavailable(let reason) = outcome else { Issue.record("expected unavailable"); return }
        #expect(reason.cause == .offline)
        #expect(reason.reason.contains("stay readable offline"))
    }

    @Test("Prefetches every exactly pinned main dependency once and reports failures by name")
    func prefetch() async {
        let transport = FakeTransport()
        transport.serve("https://pypi.org/pypi/demo/1.0/json", Fixtures.release(files: [
            (name: "demo-1.0-py3-none-any.whl", type: "bdist_wheel", url: "https://files.example/w.whl", data: Fixtures.wheel),
        ]))
        transport.serve("https://files.example/w.whl", Fixtures.wheel)
        let sources = PythonExternalSources(cacheDirectory: cacheDirectory(), transport: transport)
        let failures = await sources.prefetchPinnedDependencies(summary: summary(pins: [("demo", "1.0"), ("ghost", "9.9")], unpinned: ["loose"]))
        #expect(failures.keys.sorted() == ["ghost"])
        #expect(await sources.isDownloaded(distribution: "demo", version: "1.0"))
        #expect(transport.requests.contains { $0.contains("/loose/") } == false)
    }
}

extension PythonExternalSources {
    /// Test helper: reads the marker without awaiting the actor.
    nonisolated func isDownloadedSync(_ cache: URL, _ distribution: String, _ version: String) -> Bool {
        FileManager.default.fileExists(atPath: cache.appending(path: "deps/\(distribution)/\(version)/.complete").path)
    }
}
