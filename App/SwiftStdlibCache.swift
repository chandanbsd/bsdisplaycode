import Foundation
import ReaderIntelligence

/// Downloads and permanently caches pinned Apache-2.0 Swift stdlib & swift-foundation source files
/// in Application Support (excluded from backup) so tapping `String`, `Array`, `UUID`, `Task`, etc.
/// opens the real upstream Swift source offline after the first fetch.
enum SwiftStdlibCache {
    static func fetchLocation(for spec: SwiftUpstreamSourceSpec) async throws -> ReadingLocation {
        let localURL = try cacheFileURL(for: spec)
        let offset: Int
        if let cached = try? String(contentsOf: localURL, encoding: .utf8),
           let position = SwiftExternalSources.declarationOffset(of: spec.symbolName, in: cached) {
            offset = position
        } else {
            guard let remoteURL = spec.rawURL else {
                throw ReaderError.message("Invalid upstream source URL for \(spec.symbolName).")
            }
            var request = URLRequest(url: remoteURL)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
                throw ReaderError.message("Upstream returned an unexpected response.")
            }
            // A successful HTTP response can still be an error page. Validate it
            // before replacing an offline copy shared by several declarations.
            guard let text = String(data: data, encoding: .utf8),
                  let position = SwiftExternalSources.declarationOffset(of: spec.symbolName, in: text) else {
                throw ReaderError.message("The pinned file contains no matching declaration.")
            }
            offset = position
            try FileManager.default.createDirectory(at: localURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: localURL, options: .atomic)
        }
        let external = ExternalCode(
            kind: spec.relativePath.hasSuffix(".gyb") ? "template" : "original",
            assembly: "\(spec.moduleName) (\(spec.license))",
            version: spec.tag,
            reason: nil
        )
        return ReadingLocation(file: SourceFile(path: localURL.path, external: external), offset: offset)
    }

    private static func cacheFileURL(for spec: SwiftUpstreamSourceSpec) throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        var root = support.appending(path: "SwiftStdlib", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        return root
            .appending(path: spec.repository, directoryHint: .isDirectory)
            .appending(path: spec.tag, directoryHint: .isDirectory)
            .appending(path: spec.relativePath)
    }
}
