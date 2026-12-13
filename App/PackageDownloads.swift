import Foundation

// The Swift side of the package cache. The native calls block, so they run on their own threads.
enum PackageDownloads {
    struct Failure: Decodable, Identifiable, Equatable, Sendable {
        let name: String
        let reason: String

        var id: String { name }
    }

    // Downloads everything the workspace needs from outside it, and returns what could not be had.
    static func restore(
        _ workspace: SourceWorkspace, progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> [Failure] {
        let unavailable = [Failure(name: "Packages", reason: "They could not be saved on this iPad.")]
        guard let references, let cache = try? cacheDirectory() else { return unavailable }
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                // The workspace is held so that access to a Files folder lasts until the end.
                withExtendedLifetime(workspace) {
                    let context = Unmanaged.passRetained(Progress(progress))
                    defer { context.release() }
                    let buffer = reader_restore(workspace.root.path, references.path, cache.path, { context, finished, total in
                        guard let context else { return }
                        Unmanaged<Progress>.fromOpaque(context).takeUnretainedValue().report(Int(finished), Int(total))
                    }, context.toOpaque())
                    guard let buffer else {
                        continuation.resume(returning: unavailable)
                        return
                    }
                    defer { reader_free(buffer) }
                    let data = Data(bytes: buffer, count: strlen(buffer))
                    continuation.resume(returning: (try? JSONDecoder().decode([Failure].self, from: data)) ?? unavailable)
                }
            }
        }
    }

    // Looking up a definition may fetch original source, so it can take a few seconds.
    static func resolve(root: String, file: String, offset: Int32, decompiling: Int32) async throws -> Definition {
        guard let references else {
            throw ReaderError.message("The C# reference assemblies are unavailable.")
        }
        let cache = try cacheDirectory()
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let buffer = reader_resolve(root, file, references.path, cache.path, offset, decompiling) else {
                    continuation.resume(throwing: ReaderError.message("The definition could not be looked up."))
                    return
                }
                defer { reader_free(buffer) }
                let data = Data(bytes: buffer, count: strlen(buffer))
                continuation.resume(with: Result { try JSONDecoder().decode(Definition.self, from: data) })
            }
        }
    }

    private static var references: URL? {
        Bundle.main.url(forResource: "DotNetReference", withExtension: nil)
    }

    // Application Support, so that iPadOS does not clear it while the reader is offline.
    private static func cacheDirectory() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        var cache = support.appending(path: "Packages", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try cache.setResourceValues(options)
        return cache
    }

    private final class Progress: Sendable {
        let report: @Sendable (Int, Int) -> Void

        init(_ report: @escaping @Sendable (Int, Int) -> Void) {
            self.report = report
        }
    }
}
