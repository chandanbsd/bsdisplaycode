import Foundation
import ReaderIntelligence

enum JavaSources {
    static func folder(_ dependency: JavaDependency) -> URL? {
        guard let url = dependency.sourceURL else { return nil }
        return URL.applicationSupportDirectory.appending(path: "JavaSources")
            .appending(path: WorkspaceIndex.contentHash(of: url.absoluteString))
    }

    static func download(_ dependency: JavaDependency) async throws {
        guard let url = dependency.sourceURL, let folder = folder(dependency) else {
            throw ReaderError.message("An exact release version is required.")
        }
        let manager = FileManager.default
        if manager.fileExists(atPath: folder.path) { return }
        let (archive, response) = try await URLSession.shared.download(from: url)
        defer { try? manager.removeItem(at: archive) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url == url,
              let size = try archive.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 32 * 1024 * 1024 else {
            throw ReaderError.message("This source archive is unavailable or too large. Local reading is still available.")
        }
        let staging = folder.deletingLastPathComponent().appending(path: UUID().uuidString)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        guard reader_java_sources(archive.path, staging.path) > 0 else {
            throw ReaderError.message("No usable Java sources were found in the archive.")
        }
        try manager.moveItem(at: staging, to: folder)
    }

    static func files(_ dependency: JavaDependency) -> [SourceFile] {
        guard let root = folder(dependency), let version = dependency.version,
              let items = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else { return [] }
        let external = ExternalCode(kind: "original", assembly: dependency.module, version: version, reason: nil)
        return items.compactMap { item in
            guard let url = item as? URL, url.pathExtension == "java" else { return nil }
            return SourceFile(path: url.path, external: external)
        }
    }
}
