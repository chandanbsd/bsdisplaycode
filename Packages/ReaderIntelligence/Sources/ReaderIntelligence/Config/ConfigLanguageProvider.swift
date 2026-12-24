import Foundation

/// Configuration files whose parts have names: YAML, TOML, Dockerfiles, and systemd and Quadlet units.
struct ConfigLanguageProvider: LanguageProvider {
    static let languages: [LanguageID] = [.yaml, .toml, .dockerfile, .unitFile]

    let descriptor: LanguageDescriptor

    init(languageID: LanguageID) {
        descriptor = LanguageRegistry.builtIn.descriptor(for: languageID) ?? LanguageDescriptor(id: languageID)
    }

    func highlight(_ source: String) -> [HighlightSpan] { read(source, path: "").highlights }

    func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot {
        let contents = read(source, path: path)
        return FileIndexSnapshot(
            filePath: path, language: descriptor.id, contentHash: contentHash, declarations: contents.declarations,
            references: contents.references
        )
    }

    private func read(_ source: String, path: String) -> ConfigContents {
        switch descriptor.id {
        case .dockerfile: DockerfileReader.read(source, path: path)
        case .toml: TOMLReader.read(source, path: path)
        case .unitFile: UnitFileReader.read(source, path: path)
        default: YAMLReader.read(source, path: path)
        }
    }
}
