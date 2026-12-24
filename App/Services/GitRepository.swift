import Foundation
import ReaderIntelligence

/// A bare clone on disk, reached through the libgit2 bridge. Every call blocks until Git is done.
struct GitRepository {
    let url: URL

    static func clone(_ remote: URL, to url: URL) throws -> GitRepository {
        try check(reader_clone(remote.absoluteString, url.path))
        return GitRepository(url: url)
    }

    func fetch() throws {
        try Self.check(reader_fetch(url.path))
    }

    func defaultBranch() throws -> String? {
        let name = try Self.value { reader_default_branch(url.path, $0) }
        return name.isEmpty ? nil : name
    }

    func branches() throws -> [String] {
        try Self.value { reader_branches(url.path, $0) }.split(separator: "\n").map(String.init)
    }

    /// The commit a branch points to. It becomes a folder name, so anything but a commit identifier is refused.
    func revision(of branch: String) throws -> String {
        let revision = try Self.value { reader_revision(url.path, branch, $0) }
        guard [40, 64].contains(revision.count), revision.allSatisfy({ $0.isHexDigit && $0.isASCII && !$0.isUppercase })
        else { throw ReaderError("Git returned an invalid commit identifier.") }
        return revision
    }

    /// Writes the files of a commit that a workspace shows or needs for analysis.
    func export(_ revision: String, to directory: URL) throws {
        try Self.check(reader_export(url.path, revision, directory.path, { folder, name in
            guard let folder, let name, let folder = String(validatingCString: folder),
                  let name = String(validatingCString: name) else { return Int32(READER_SKIP_FILE) }
            return switch LanguageRegistry.builtIn.exportVisibility(ofPath: folder + name) {
            case .shown: Int32(READER_KEEP_FILE)
            case .shownIfText: Int32(READER_KEEP_IF_TEXT)
            case .hidden: Int32(READER_SKIP_FILE)
            }
        }, { contents, size in
            let start = UnsafeRawBufferPointer(start: contents, count: min(size, PlainText.sampleSize))
            return PlainText.accepts(start: start, fileSize: size) ? 1 : 0
        }))
    }

    /// Bridge functions return an error message, or null when they succeed.
    private static func check(_ message: NativeBuffer.Pointer?) throws {
        if let message = NativeBuffer.git(message) { throw ReaderError(message) }
    }

    private static func value(
        _ operation: (UnsafeMutablePointer<NativeBuffer.Pointer?>) -> NativeBuffer.Pointer?
    ) throws -> String {
        var output: NativeBuffer.Pointer?
        let message = operation(&output)
        let value = NativeBuffer.git(output)
        try check(message)
        return value ?? ""
    }
}
