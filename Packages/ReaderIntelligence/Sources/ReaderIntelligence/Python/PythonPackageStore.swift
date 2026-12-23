import Foundation

/// One downloaded version of a Python distribution.
struct PythonPackageRelease: Hashable, Sendable {
    let distribution: String
    let version: String
    let license: String
}

enum PythonPackageError: Error {
    case notFound(String)
    case integrity(String)
    case unsupported(String)

    var unavailable: PythonUnavailable {
        switch self {
        case .notFound(let message): PythonUnavailable(cause: .notFound, reason: message)
        case .integrity(let message): PythonUnavailable(cause: .integrity, reason: message)
        case .unsupported(let message): PythonUnavailable(cause: .unsupported, reason: message)
        }
    }
}

/// PyPI's description of one release.
struct PyPIRelease: Decodable {
    struct Info: Decodable {
        let license: String?
        let license_expression: String?
        let classifiers: [String]?
    }

    struct File: Decodable {
        struct Digests: Decodable { let sha256: String? }
        let filename: String
        let packagetype: String
        let url: String
        let size: Int?
        let digests: Digests?
    }

    let info: Info
    let urls: [File]
}

/// Python distributions downloaded from PyPI and unpacked as text. Each archive is checked against its
/// published SHA-256 before it is opened, and nothing in it is ever run.
actor PythonPackageStore {
    private static let maxMetadataBytes = 8 << 20
    private static let maxArchiveBytes = 120 << 20
    /// Written last, so a folder that has it holds a complete release.
    private static let marker = ".complete"

    private struct Metadata: Codable {
        let license: String
        let filename: String
        let sha256: String
    }

    private let directory: URL
    private let transport: any SourceTransport
    private var downloads: [String: Task<PythonPackageRelease, any Error>] = [:]

    init(directory: URL, transport: any SourceTransport) {
        self.directory = directory
        self.transport = transport
    }

    /// A release's folder, relative to the store's directory.
    static func path(distribution: String, version: String) -> String {
        let folder = version.map { $0.isLetter || $0.isNumber || ".-_+".contains($0) ? $0 : "_" }
        return "deps/\(distribution)/\(String(folder))"
    }

    /// The release, downloaded unless it is already saved. Concurrent requests share one download.
    func release(distribution: String, version: String) async throws -> PythonPackageRelease {
        let key = "\(distribution)@\(version)"
        if let running = downloads[key] { return try await running.value }
        let folder = directory.appending(
            path: Self.path(distribution: distribution, version: version), directoryHint: .isDirectory
        )
        if let data = try? Data(contentsOf: folder.appending(path: Self.marker)),
           let metadata = try? JSONDecoder().decode(Metadata.self, from: data) {
            return PythonPackageRelease(distribution: distribution, version: version, license: metadata.license)
        }
        let task = Task { [transport] in
            try await Self.download(distribution: distribution, version: version, into: folder, transport: transport)
        }
        downloads[key] = task
        defer { downloads[key] = nil }
        return try await task.value
    }

    // MARK: - Downloading

    private static func download(
        distribution: String, version: String, into directory: URL, transport: any SourceTransport
    ) async throws -> PythonPackageRelease {
        let encodedVersion = version.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? version
        guard let metadataURL = URL(string: "https://pypi.org/pypi/\(distribution)/\(encodedVersion)/json") else {
            throw PythonPackageError.notFound("'\(distribution)' is not a valid package name.")
        }
        let metadataResponse = try await transport.get(metadataURL, maxBytes: maxMetadataBytes)
        if metadataResponse.status == 404 {
            throw PythonPackageError.notFound("PyPI has no release \(version) of '\(distribution)'.")
        }
        guard metadataResponse.isSuccess,
              let release = try? JSONDecoder().decode(PyPIRelease.self, from: metadataResponse.data) else {
            throw PythonPackageError.notFound("PyPI did not describe \(distribution) \(version) in a form this reader understands.")
        }
        guard let file = chooseFile(release.urls), let url = URL(string: file.url), url.scheme == "https" else {
            throw PythonPackageError.unsupported("PyPI lists no wheel or source distribution of '\(distribution)' \(version) that this reader can read.")
        }
        guard let expected = file.digests?.sha256?.lowercased(), expected.count == 64 else {
            throw PythonPackageError.integrity("PyPI publishes no SHA-256 for \(file.filename), so it was not downloaded.")
        }

        let archive = try await transport.get(url, maxBytes: maxArchiveBytes)
        guard archive.isSuccess else {
            throw PythonPackageError.notFound("PyPI did not serve \(file.filename) (status \(archive.status)).")
        }
        let actual = ContentHash.hex(of: archive.data)
        guard actual == expected else {
            throw PythonPackageError.integrity("\(file.filename) does not match its published SHA-256, so it was discarded.")
        }

        // Unpack into a fresh directory and move it into place, so a failure never leaves a partial release.
        let staging = directory.deletingLastPathComponent().appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var licenseText: String?
        do {
            if file.packagetype == "bdist_wheel" {
                licenseText = try unpackWheel(archive.data, into: staging)
            } else {
                try unpackSourceDistribution(archive.data, into: staging)
            }
        } catch let error as ArchiveError {
            throw PythonPackageError.unsupported("\(file.filename) could not be read: \(error.localizedDescription)")
        }

        let license = licenseDescription(release.info, metadataLicense: licenseText)
        let meta = Metadata(license: license, filename: file.filename, sha256: actual)
        try JSONEncoder().encode(meta).write(to: staging.appending(path: marker))
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: staging, to: directory)
        return PythonPackageRelease(distribution: distribution, version: version, license: license)
    }

    /// A pure-Python wheel when there is one, otherwise the source distribution, otherwise the smallest
    /// wheel. Platform wheels still carry the package's Python files.
    static func chooseFile(_ files: [PyPIRelease.File]) -> PyPIRelease.File? {
        func isPure(_ name: String) -> Bool { name.hasSuffix("-none-any.whl") }
        if let pure = files.first(where: { $0.packagetype == "bdist_wheel" && isPure($0.filename) }) { return pure }
        if let sdist = files.first(where: { $0.packagetype == "sdist" && $0.filename.hasSuffix(".tar.gz") }) { return sdist }
        return files.filter { $0.packagetype == "bdist_wheel" }.min { ($0.size ?? .max) < ($1.size ?? .max) }
    }

    private static func isReadablePythonFile(_ path: String) -> Bool {
        path.hasSuffix(".py") || path.hasSuffix(".pyi")
    }

    // MARK: - Unpacking

    /// Writes a wheel's Python files and returns the license its metadata declares, if any.
    private static func unpackWheel(_ data: Data, into directory: URL) throws -> String? {
        let archive = try ZipArchive(data: data)
        _ = try archive.extract(to: directory) { isReadablePythonFile($0) && !$0.contains(".data/") }
        guard let metadata = archive.members.first(where: { $0.path.hasSuffix(".dist-info/METADATA") }),
              let body = try? archive.read(metadata) else { return nil }
        return metadataLicense(String(decoding: body, as: UTF8.self))
    }

    /// Writes a source distribution's Python files without the `name-version/` folder that wraps them all.
    private static func unpackSourceDistribution(_ data: Data, into directory: URL) throws {
        for entry in try TarGzArchive.extract(data, include: { path, _ in isReadablePythonFile(path) }) {
            guard let slash = entry.path.firstIndex(of: "/") else { continue }
            try ArchivePath.write(entry.data, to: String(entry.path[entry.path.index(after: slash)...]), in: directory)
        }
    }

    // MARK: - Licenses

    /// The license in a wheel's METADATA. Its headers end at the first empty line, where the README begins.
    private static func metadataLicense(_ metadata: String) -> String? {
        for line in metadata.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if line.isEmpty { break }
            for key in ["License-Expression:", "License:"] where line.hasPrefix(key) {
                let value = line.dropFirst(key.count).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty, value != "UNKNOWN", value.count <= 80 { return value }
            }
        }
        return nil
    }

    static func licenseDescription(_ info: PyPIRelease.Info, metadataLicense: String?) -> String {
        if let expression = info.license_expression, !expression.isEmpty { return expression }
        if let metadataLicense { return metadataLicense }
        if let classifier = info.classifiers?.first(where: { $0.hasPrefix("License ::") }) {
            return classifier.split(separator: ":").last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "License declared"
        }
        if let license = info.license, !license.isEmpty, license.count <= 60, !license.contains("\n") { return license }
        return "License not declared"
    }
}
