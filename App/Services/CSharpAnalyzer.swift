import Foundation
import ReaderIntelligence

/// C# analysis by the native Roslyn library: colors, definitions and the packages they lead into.
///
/// Its calls block, some of them on the network, so they run on their own threads.
struct CSharpAnalyzer: Sendable {
    /// Something a workspace needs that could not be downloaded.
    struct DownloadFailure: Decodable, Identifiable, Equatable, Sendable {
        let name: String
        let reason: String

        var id: String { name }
    }

    enum Definition: Sendable {
        case found(ReadingLocation)
        /// The only way to show the definition is to decompile it, which the person has not been asked about yet.
        case needsWaiver(assembly: String)
    }

    func highlight(_ source: String) -> [HighlightSpan] {
        NativeBuffer.semantics(reader_highlight(source)) ?? []
    }

    // MARK: - Definitions

    private struct Answer: Decodable {
        struct Assembly: Decodable {
            let assembly: String
            let version: String
        }

        /// Relative to the workspace, or absolute for external code.
        let path: String?
        let offset: Int?
        let message: String?
        let external: ExternalCode?
        let waiver: Assembly?
    }

    /// Looks up the name at an offset. Fetching original source can take a few seconds.
    func definition(at offset: Int, in file: SourceFile, of workspace: SourceWorkspace) async throws -> Definition {
        let references = try Self.references
        let cache = try StorageDirectory.nuGetPackages.create()
        let permission = DecompilingPermission.current(for: workspace)
        let answer: Answer? = await Self.runBlocking(qos: .userInitiated) {
            withExtendedLifetime(workspace) {
                NativeBuffer.semantics(reader_resolve(
                    workspace.root.path, workspace.url(of: file).path, references.path, cache.path,
                    Int32(clamping: offset), permission.rawValue
                ))
            }
        }
        if let waiver = answer?.waiver { return .needsWaiver(assembly: "\(waiver.assembly) \(waiver.version)") }
        if let path = answer?.path, let offset = answer?.offset {
            if let external = answer?.external {
                return .found(ReadingLocation(file: SourceFile(path: path, external: external), offset: offset))
            }
            if let file = workspace.file(at: path) { return .found(ReadingLocation(file: file, offset: offset)) }
        }
        throw ReaderError(answer?.message ?? "There is no source definition at this position.")
    }

    // MARK: - Packages

    /// Downloads everything the workspace needs from outside it, and returns what could not be had.
    func downloadPackages(
        for workspace: SourceWorkspace, progress: @escaping @Sendable (_ finished: Int, _ total: Int) -> Void
    ) async -> [DownloadFailure] {
        let unavailable = [DownloadFailure(name: "Packages", reason: "They could not be saved on this iPad.")]
        guard let references = try? Self.references, let cache = try? StorageDirectory.nuGetPackages.create() else {
            return unavailable
        }
        return await Self.runBlocking(qos: .utility) {
            // The workspace is held so that access to a Files folder lasts until the end.
            withExtendedLifetime(workspace) {
                let context = Unmanaged.passRetained(ProgressReport(progress))
                defer { context.release() }
                return NativeBuffer.semantics(reader_restore(
                    workspace.root.path, references.path, cache.path, { context, finished, total in
                        guard let context else { return }
                        Unmanaged<ProgressReport>.fromOpaque(context).takeUnretainedValue()
                            .send(Int(finished), Int(total))
                    }, context.toOpaque()
                ))
            }
        } ?? unavailable
    }

    private final class ProgressReport: Sendable {
        let send: @Sendable (Int, Int) -> Void

        init(_ send: @escaping @Sendable (Int, Int) -> Void) {
            self.send = send
        }
    }

    /// The .NET reference assemblies in the app bundle.
    private static var references: URL {
        get throws {
            guard let url = Bundle.main.url(forResource: "DotNetReference", withExtension: nil) else {
                throw ReaderError("The C# reference assemblies are unavailable.")
            }
            return url
        }
    }

    private static func runBlocking<Value: Sendable>(
        qos: DispatchQoS.QoSClass, _ work: @escaping @Sendable () -> Value
    ) async -> Value {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: qos).async { continuation.resume(returning: work()) }
        }
    }
}
