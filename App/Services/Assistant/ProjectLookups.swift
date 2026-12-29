import Foundation
import ReaderAssistant
import ReaderIntelligence

/// Reads the open workspace, and the library code the app can show for it, on behalf of a model. It never reaches
/// another workspace and never downloads or decompiles more than following a name in the reader would.
struct ProjectLookups: CodeLookups {
    private static let maxOccurrences = 4
    private static let maxMatches = 40
    /// A search reads files one by one, so it ends after this much text.
    private static let maxSearchedBytes = 30_000_000

    let workspace: SourceWorkspace
    let intelligence: WorkspaceIntelligence
    let csharp: CSharpAnalyzer
    /// The file the question is about, and the text it had then.
    let file: SourceFile
    let source: String

    /// Code to show a model, or a reason why there is none.
    private enum Place {
        case code(name: String, source: String, offset: Int)
        case explanation(String)
    }

    // MARK: - Definitions

    func definition(of name: String, in path: String?, characterLimit: Int) async -> LookupAnswer {
        let simple = SourceNames.simple(name)
        guard !simple.isEmpty else { return .nothing("'\(name)' is not a name.") }
        var explanation: String?
        let (used, text) = usedFile(path)
        for offset in SourceNames.offsets(of: simple, in: text, limit: Self.maxOccurrences) {
            guard !Task.isCancelled else { break }
            switch await place(at: offset, in: used) {
            case .code(let name, let source, let offset):
                return excerpt(of: source, at: offset, in: name, characterLimit: characterLimit)
            case .explanation(let reason): explanation = reason
            case nil: continue
            }
        }
        if let symbol = await declarations(named: simple).first, let text = readable(symbol.filePath) {
            return excerpt(of: text, at: symbol.range.offset, in: symbol.filePath, characterLimit: characterLimit)
        }
        if let explanation { return .nothing(explanation) }
        let found = await search(for: simple, characterLimit: characterLimit)
        return found.isError ? found : LookupAnswer(
            "No definition of \(simple) was found from here. It appears in these places:\n\(found.text)", files: found.files
        )
    }

    private func usedFile(_ path: String?) -> (SourceFile, String) {
        guard let path, let other = projectFile(path), other != file, let text = try? workspace.text(of: other) else {
            return (file, source)
        }
        return (other, text)
    }

    private func place(at offset: Int, in file: SourceFile) async -> Place? {
        if file.isCSharp {
            switch try? await csharp.definition(at: offset, in: file, of: workspace) {
            case .found(let location):
                guard let text = try? workspace.text(of: location.file), !SecretFiles.contains(location.file.path) else { return nil }
                return .code(name: location.file.subjectPath, source: text, offset: location.offset ?? 0)
            case .needsWaiver(let assembly):
                return .explanation("It is in \(assembly), which is only available compiled. The person has not allowed decompiling it.")
            case nil: return nil
            }
        }
        guard file.hasIndexedNames else { return nil }
        switch await intelligence.destination(at: offset, in: file.path) {
        case .source(let target):
            guard let text = readable(target.filePath) else { return nil }
            return .code(name: Self.shownPath(target.filePath), source: text, offset: target.offset)
        case .library(let location):
            guard let text = try? WorkspaceDirectory.text(of: location.fileURL) else { return nil }
            let name = "\(location.packageName) \(location.version)/\(location.fileURL.lastPathComponent)"
            return .code(name: name, source: text, offset: location.offset)
        case .candidates(let targets, let reason):
            let places = targets.filter { !SecretFiles.contains($0.filePath) }.prefix(8).map { "\(Self.shownPath($0.filePath)):\($0.line) \($0.title)" }
            return .explanation("\(reason)\n\(places.joined(separator: "\n"))")
        case .documentation(let fallback): return .explanation("\(fallback.symbolName): \(fallback.reason)")
        case .unavailable: return nil
        }
    }

    private func excerpt(of source: String, at offset: Int, in name: String, characterLimit: Int) -> LookupAnswer {
        let line = NumberedSource(source).line(at: offset)
        // Two lines above usually have the attributes or the end of a comment.
        let excerpt = CodeExcerpt(of: source, from: line - 2, characterLimit: min(characterLimit, 6000))
        return LookupAnswer("\(name), from line \(excerpt.lines.lowerBound). It is declared at line \(line).\n\(excerpt.text)", files: [name])
    }

    // MARK: - Search

    func search(for name: String, characterLimit: Int) async -> LookupAnswer {
        let simple = SourceNames.simple(name)
        guard !simple.isEmpty else { return .nothing("'\(name)' is not a name.") }
        var lines = await declarations(named: simple).prefix(10).map { symbol in
            "\(symbol.filePath):\(symbol.range.line) declares \(symbol.kind.rawValue) \(symbol.qualifiedName)"
        }
        lines += mentions(of: simple)
        var text = ""
        for line in lines.prefix(Self.maxMatches) where text.count + line.count < characterLimit { text += line + "\n" }
        // No file was opened for the model beyond these lines, but their text went to it.
        let files = Set(text.split(separator: "\n").compactMap { $0.split(separator: ":").first.map(String.init) })
        return text.isEmpty ? .nothing("Nothing in the project is named \(simple).") : LookupAnswer(text, files: files.sorted())
    }

    private func declarations(named name: String) async -> [SymbolDeclaration] {
        await intelligence.symbols(matching: name).filter {
            $0.name == name && workspace.file(at: $0.filePath) != nil && !SecretFiles.contains($0.filePath)
        }
    }

    private func mentions(of name: String) -> [String] {
        var found: [String] = []
        var searched = 0
        // Files of the same language are the likely ones, and tests seldom explain anything.
        let extensionInUse = (file.name as NSString).pathExtension
        let files = workspace.files.filter { ($0.name as NSString).pathExtension == extensionInUse && !SecretFiles.contains($0.path) }
        for file in files {
            guard found.count < Self.maxMatches, searched < Self.maxSearchedBytes, !Task.isCancelled else { break }
            guard let text = try? workspace.text(of: file) else { continue }
            searched += text.utf8.count
            let offsets = SourceNames.offsets(of: name, in: text, limit: 3)
            guard !offsets.isEmpty else { continue }
            let numbered = NumberedSource(text)
            for line in Set(offsets.map(numbered.line(at:))).sorted() {
                let start = numbered.lineStarts[line - 1]
                let whole = (text as NSString).lineRange(for: NSRange(location: start, length: 0))
                let content = (text as NSString).substring(with: whole).trimmingCharacters(in: .whitespacesAndNewlines)
                found.append("\(file.path):\(line) \(content.prefix(160))")
            }
        }
        return found
    }

    // MARK: - Files

    func file(at path: String, from line: Int, characterLimit: Int) async -> LookupAnswer {
        guard let file = projectFile(path) else {
            let name = (path as NSString).lastPathComponent
            let similar = workspace.files.filter { $0.name == name && !SecretFiles.contains($0.path) }.prefix(5).map(\.path)
            return .nothing(similar.isEmpty ? "The project has no file at \(path)." : "Did you mean one of these?\n\(similar.joined(separator: "\n"))")
        }
        guard let text = readable(file.path) else { return .nothing("This file cannot be read here.") }
        let excerpt = CodeExcerpt(of: text, from: line, characterLimit: characterLimit)
        return LookupAnswer(
            "\(file.path), lines \(excerpt.lines.lowerBound) to \(excerpt.lines.upperBound) of \(excerpt.lineCount)\n\(excerpt.text)",
            files: [file.path]
        )
    }

    private func projectFile(_ path: String) -> SourceFile? {
        workspace.file(at: path.hasPrefix("./") ? String(path.dropFirst(2)) : path)
    }

    /// The text at a path of the workspace, or at the absolute path of saved library source that the index led to.
    private func readable(_ path: String) -> String? {
        guard !SecretFiles.contains(path) else { return nil }
        return path.hasPrefix("/") ? try? WorkspaceDirectory.text(of: URL(filePath: path)) : try? workspace.text(at: path)
    }

    /// Library files have absolute paths, which say more about the iPad than about the code.
    private static func shownPath(_ path: String) -> String {
        path.hasPrefix("/") ? (path as NSString).lastPathComponent : path
    }
}

extension SourceFile {
    /// The path as it is shown to a model and kept with a conversation.
    var subjectPath: String { external.map { "\($0.library) \($0.version)/\(name)" } ?? path }
}
