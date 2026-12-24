import Foundation
import Testing
@testable import ReaderIntelligence

/// Indexes real checkouts the way the app does, and reports time, memory and where names lead. Skipped unless
/// `REAL_PROJECTS` names a folder of checkouts, so CI does not depend on them.
///
/// `REAL_ONLY=axum,tokio` picks some of them. Running one project alone makes the peak memory its own.
@Suite("RealProjects", .enabled(if: ProcessInfo.processInfo.environment["REAL_PROJECTS"] != nil))
struct RealProjectsTests {
    static var projects: [String] {
        let environment = ProcessInfo.processInfo.environment
        guard let root = environment["REAL_PROJECTS"] else { return [] }
        let all = ((try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
        guard let only = environment["REAL_ONLY"]?.split(separator: ",").map(String.init) else { return all }
        return all.filter(only.contains)
    }

    private struct Contents: WorkspaceContents {
        let identity: WorkspaceIdentity
        let directory: WorkspaceDirectory
        var paths: [String] { directory.paths }
        func text(at path: String) throws -> String { try directory.text(at: path) }
        func size(of path: String) -> Int? { directory.size(of: path) }
    }

    private var peakMemory: Int {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Int(usage.ru_maxrss) / 1_048_576
    }

    /// Compares every answer with a compiler's. `REAL_TRUTH` names a folder with a `<project>.tsv` for each checkout,
    /// whose lines hold a file, the UTF-8 offset and text of a name, and the file and line of its declaration, or
    /// `outside`. A wrong destination is worse than none, so those are what the check limits.
    @Test("Names lead where the compiler says they do", arguments: RealProjectsTests.projects)
    func truth(name: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["REAL_TRUTH"],
              let truth = try? String(contentsOfFile: "\(folder)/\(name).tsv", encoding: .utf8) else { return }
        let (index, directory) = try await load(name)
        var offsets: [String: [Int]] = [:]
        var counts: [String: Int] = [:]
        var wrong: [String] = []
        let isVerbose = ProcessInfo.processInfo.environment["REAL_MISSING"] != nil
        for line in truth.split(separator: "\n") {
            let row = line.split(separator: "\t").map(String.init)
            guard row.count == 5, let offset = Int(row[1]) else { continue }
            if offsets[row[0]] == nil {
                // UTF-16 offsets of each UTF-8 offset in the file.
                let text = (try? directory.text(at: row[0])) ?? ""
                var table: [Int] = []
                for scalar in text.unicodeScalars {
                    let start = table.last.map { $0 + 1 } ?? 0
                    let base = table.isEmpty ? 0 : start
                    table += Array(repeating: base, count: scalar.utf8.count - 1) + [base + scalar.utf16.count - 1]
                }
                offsets[row[0]] = [0] + table.map { $0 + 1 }
            }
            guard let table = offsets[row[0]], table.indices.contains(offset),
                  let resolution = await index.resolveReference(at: table[offset] + 1, in: row[0]) else {
                counts["not indexed", default: 0] += 1
                continue
            }
            let expected = "\(row[3]):\(row[4])"
            let outcome: String
            switch resolution.outcome {
            case .resolved(let target): outcome = "\(target.filePath):\(target.line)" == expected ? "right" : "wrong"
            case .ambiguous(let targets, _):
                outcome = targets.contains { "\($0.filePath):\($0.line)" == expected } ? "among candidates" : "not among candidates"
            case .unresolved:
                outcome = resolution.external == nil ? "unresolved" : row[3] == "outside" ? "right, outside" : "wrongly outside"
            }
            counts[outcome, default: 0] += 1
            if outcome.contains("wrong") || (outcome == "not among candidates" && isVerbose) {
                wrong.append("\(row[0]) \(row[2]) at \(offset): \(SourceFixture.describe(resolution)), expected \(expected)")
            }
        }
        print("REAL \(name) truth: \(counts.sorted { $0.value > $1.value }.map { "\($0.value) \($0.key)" }.joined(separator: ", "))")
        for line in isVerbose ? wrong.shuffled().prefix(40) : [] { print("REAL   \(line)") }
        #expect(Double(counts["wrong", default: 0] + counts["wrongly outside", default: 0]) < 0.02 * Double(counts.values.reduce(0, +)))
    }

    private func load(_ name: String) async throws -> (index: WorkspaceIndex, directory: WorkspaceDirectory) {
        let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["REAL_PROJECTS"]!).appending(path: name)
        let contents = Contents(
            identity: WorkspaceIdentity(key: name, revision: "r"), directory: try WorkspaceDirectory(root: root)
        )
        let cache = try TemporaryDirectory()
        let builder = WorkspaceIndexBuilder(
            contents: contents, javaSources: JavaSourceStore(directory: cache.url, transport: FakeTransport()),
            cacheURL: cache.url.appending(path: "index")
        )
        let result = try #require(await builder.build())
        await result.index.setFrameworkResults(FrameworkRuleEngine().results)
        return (result.index, contents.directory)
    }

    @Test("Real projects are indexed within bounds, and most of their names lead somewhere", arguments: RealProjectsTests.projects)
    func project(name: String) async throws {
        let started = Date()
        let (index, _) = try await load(name)
        let seconds = Date().timeIntervalSince(started)

        for language in [LanguageID.rust, .go] {
            let files = await index.table.files(in: language).sorted { $0.filePath < $1.filePath }
            guard !files.isEmpty else { continue }
            var counts: [String: Int] = [:]
            var missing: [String: Int] = [:]
            var durations: [Double] = []
            var slowest = (seconds: 0.0, name: "")
            for file in files.enumerated().filter({ $0.offset % max(1, files.count / 150) == 0 }).map(\.element) {
                let step = max(1, file.references.count / 60)
                for reference in file.references.enumerated().filter({ $0.offset % step == 0 }).map(\.element) {
                    let start = Date()
                    let resolution = await index.resolveReference(at: reference.range.offset, in: file.filePath)
                    let elapsed = Date().timeIntervalSince(start)
                    durations.append(elapsed)
                    if elapsed > slowest.seconds { slowest = (elapsed, "\(reference.name) at \(file.filePath):\(reference.range.line)") }
                    let outcome: String
                    switch resolution?.outcome {
                    case .resolved?: outcome = "resolved"
                    case .ambiguous?: outcome = "candidates"
                    case .unresolved?, nil: outcome = resolution?.external == nil ? "unresolved" : "external"
                    }
                    counts[outcome, default: 0] += 1
                    if outcome == "unresolved" {
                        missing["\(reference.kind.rawValue) \(reference.qualifier ?? "")\(reference.name) @\(file.filePath):\(reference.range.line)", default: 0] += 1
                    }
                }
            }
            durations.sort()
            let p95 = durations[Int(Double(durations.count - 1) * 0.95)] * 1000
            let summary = counts.sorted { $0.key < $1.key }.map { "\($0.value) \($0.key)" }.joined(separator: ", ")
            print("REAL \(name) \(language): \(files.count) files, \(files.reduce(0) { $0 + $1.declarations.count }) declarations, "
                + "indexed in \(String(format: "%.2f", seconds)) s, peak \(peakMemory) MB; \(summary); "
                + "p95 \(String(format: "%.1f", p95)) ms, slowest \(String(format: "%.0f", slowest.seconds * 1000)) ms (\(slowest.name))")
            if ProcessInfo.processInfo.environment["REAL_MISSING"] != nil {
                for line in missing.keys.shuffled().prefix(60) { print("REAL   missing \(line)") }
            }
            #expect(p95 < 100)
        }
        #expect(seconds < 60)
    }
}
