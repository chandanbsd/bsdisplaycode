import Foundation
import ReaderIntelligence

/// Downloads Python standard-library, stub and dependency source over HTTPS. Responses larger than the
/// caller's limit are refused.
struct URLSessionPythonTransport: PythonSourceTransport {
    func get(_ url: URL, maxBytes: Int) async throws -> PythonSourceResponse {
        guard url.scheme == "https" else { throw URLError(.appTransportSecurityRequiresSecureConnection) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("BSDisplayCode/1.0 (source reader)", forHTTPHeaderField: "User-Agent")
        // Large wheels are written to a temporary file and mapped, so memory stays bounded.
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if size > maxBytes { throw URLError(.dataLengthExceedsMaximum) }
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return PythonSourceResponse(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
    }
}

enum PythonSourceCache {
    /// Application Support, excluded from backup like the Swift standard-library cache. The files can be
    /// downloaded again, so they never need to travel with a device backup.
    static func directory() -> URL {
        let support = (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )) ?? FileManager.default.temporaryDirectory
        var root = support.appending(path: "PythonSources", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? root.setResourceValues(values)
        return root
    }
}

enum PythonDownloadState: Equatable {
    case idle
    case running
    case finished(failures: [String: String])
}

extension ExternalCode {
    init(python location: PythonExternalLocation) {
        self.init(
            kind: location.kind == .source ? "python-source" : "python-interface",
            assembly: "\(location.packageName) (\(location.license))",
            version: [location.version, location.note].compactMap { $0 }.joined(separator: " · "),
            reason: nil
        )
    }
}
