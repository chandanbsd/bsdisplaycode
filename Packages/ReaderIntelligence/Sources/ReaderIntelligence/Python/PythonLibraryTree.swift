import Foundation

/// A set of source files that one lookup runs against: CPython's `Lib/`, typeshed's `stdlib/`, or the
/// unpacked files of one dependency release.
struct PythonLibraryTree: Sendable {
    let id: String
    let displayName: String
    let packageName: String
    let version: String
    let license: String
    let kind: LibraryLocation.Kind
    let note: String?
    let importRoots: [String]
    /// A URL for a relative path, or `nil` when the files are already on disk.
    private let remote: (@Sendable (String) -> URL?)?
    private let localBase: String

    func candidatePaths(forModule dotted: String) -> [String] {
        let path = dotted.replacingOccurrences(of: ".", with: "/")
        var result: [String] = []
        let extensions = kind == .interface ? ["pyi"] : ["py", "pyi"]
        for root in importRoots {
            let base = root.isEmpty ? path : "\(root)/\(path)"
            for ext in extensions { result.append("\(base).\(ext)") }
            for ext in extensions { result.append("\(base)/__init__.\(ext)") }
        }
        return result
    }

    func remoteURL(for relative: String) -> URL? { remote?(relative) }

    /// Dependency trees are unpacked on disk and have nothing to ask the network about.
    var hasRemote: Bool { remote != nil }

    func localURL(for relative: String, cache: URL) -> URL {
        cache.appending(path: "\(localBase)/\(relative)")
    }

    static func cpython(ref: String, version: String, note: String?) -> PythonLibraryTree {
        PythonLibraryTree(
            id: "cpython/\(ref)", displayName: "CPython \(version)", packageName: "CPython", version: version,
            license: PythonSourcePins.cpythonLicense, kind: .source, note: note, importRoots: ["Lib"],
            remote: { URL(string: "https://raw.githubusercontent.com/python/cpython/\(ref)/\($0)") },
            localBase: "cpython/\(ref)"
        )
    }

    static func typeshed(note: String?) -> PythonLibraryTree {
        let commit = PythonSourcePins.typeshedCommit
        return PythonLibraryTree(
            id: "typeshed/\(commit)", displayName: "typeshed", packageName: "typeshed", version: String(commit.prefix(7)),
            license: PythonSourcePins.typeshedLicense, kind: .interface,
            note: note, importRoots: ["stdlib"],
            remote: { URL(string: "https://raw.githubusercontent.com/python/typeshed/\(commit)/\($0)") },
            localBase: "typeshed/\(commit)"
        )
    }

    static func dependency(_ release: PythonPackageRelease) -> PythonLibraryTree {
        let base = PythonPackageStore.path(distribution: release.distribution, version: release.version)
        return PythonLibraryTree(
            id: base, displayName: "\(release.distribution) \(release.version)", packageName: release.distribution,
            version: release.version, license: release.license, kind: .source, note: nil,
            importRoots: ["", "src"], remote: nil, localBase: base
        )
    }
}
