import Foundation
import Testing
@testable import ReaderIntelligence

/// A small workspace written in a test, and short forms for following the names in it.
struct SourceFixture {
    let files: [String: String]
    let index: WorkspaceIndex

    init(_ files: [String: String], results: [FrameworkResultRule] = []) async {
        self.files = files
        index = WorkspaceIndex()
        let registry = LanguageRegistry.builtIn
        for (path, text) in files {
            guard let id = registry.descriptor(forPath: path)?.id, let provider = registry.provider(for: id) else { continue }
            await index.insert(provider.index(source: text, path: path, contentHash: ContentHash.hex(of: text)))
        }
        let manifests = files.filter { ($0.key as NSString).lastPathComponent == "Cargo.toml" }
        await index.setCargoPackages(CargoParser.packages(in: manifests))
        await index.setGoModules(
            files.compactMap { path, text in
                (path as NSString).lastPathComponent == "go.mod" ? GoModuleParser.module(text, at: path) : nil
            },
            workspaceFiles: files.filter { ($0.key as NSString).lastPathComponent == "go.work" }.map {
                GoModuleParser.workspaceFile($0.value, at: $0.key)
            }
        )
        await index.setFrameworkResults(FrameworkResults(results))
    }

    /// The offset of `name` in the first place that `path` has `snippet`.
    func offset(of name: String, in snippet: String, _ path: String) -> Int {
        let text = files[path]! as NSString
        let place = text.range(of: snippet)
        precondition(place.location != NSNotFound, "'\(snippet)' is not in \(path)")
        let found = text.range(of: name, options: [], range: place)
        precondition(found.location != NSNotFound, "'\(name)' is not in '\(snippet)'")
        return found.location
    }

    /// Where a name leads, in one line: `src/lib.rs:3`, `candidates a.rs:1 b.rs:2`, `external serde::Serialize` or
    /// `unresolved`.
    func follow(_ name: String, in snippet: String, _ path: String) async -> String {
        guard let resolution = await index.resolveReference(at: offset(of: name, in: snippet, path), in: path) else {
            return "no reference"
        }
        return Self.describe(resolution)
    }

    static func describe(_ resolution: ReferenceResolution) -> String {
        switch resolution.outcome {
        case .resolved(let target): "\(target.filePath):\(target.line)"
        case .ambiguous(let targets, _): "candidates " + targets.map { "\($0.filePath):\($0.line)" }.joined(separator: " ")
        case .unresolved: resolution.external.map { "external \($0.dotted)" } ?? "unresolved"
        }
    }

    func declaration(_ qualifiedName: String, _ path: String, kind: SymbolKind? = nil) async -> SymbolDeclaration? {
        await index.file(at: path)?.declarations.first { $0.qualifiedName == qualifiedName && (kind == nil || $0.kind == kind) }
    }
}
