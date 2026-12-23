import Foundation

/// The rule packs a reader has imported, saved between launches and shared by every open workspace.
public actor FrameworkRuleStore {
    private let directory: URL
    private var loadedEngine: FrameworkRuleEngine?

    public init(directory: URL) {
        self.directory = directory
    }

    public var packs: [FrameworkRulePack] { engine.packs }

    /// The rules in use, read from disk the first time. A saved pack that this version refuses is left out and
    /// kept on disk.
    var engine: FrameworkRuleEngine {
        if let loadedEngine { return loadedEngine }
        var engine = FrameworkRuleEngine()
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension.lowercased() == "json" {
            if let data = try? Data(contentsOf: file) { _ = try? engine.importPack(from: data) }
        }
        loadedEngine = engine
        return engine
    }

    public func importPack(from data: Data) throws {
        var updated = engine
        let pack = try updated.importPack(from: data)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: file(for: pack.id), options: .atomic)
        loadedEngine = updated
    }

    public func removePack(id: String) throws {
        var updated = engine
        updated.removePack(id: id)
        guard updated.packs.count < engine.packs.count else { return }
        let file = file(for: id)
        if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        loadedEngine = updated
    }

    /// A readable file name that stays unique when two identifiers differ only in characters it cannot hold.
    private func file(for id: String) -> URL {
        let name = String(id.map { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) ? $0 : "_" })
        return directory.appending(path: "\(name)-\(ContentHash.hex(of: id).prefix(12)).json")
    }
}
