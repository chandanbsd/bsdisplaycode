import Foundation
import ReaderIntelligence

/// A file the reader can open: one of the workspace, or external code from a cache of downloaded libraries.
struct SourceFile: Identifiable, Hashable, Sendable {
    /// Relative to the workspace, or absolute for external code.
    let path: String
    /// Where the code came from, when it is not part of the workspace.
    var external: ExternalCode?

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var language: LanguageDescriptor? { LanguageRegistry.builtIn.descriptor(forPath: path) }
    var isCSharp: Bool { language?.id == .csharp }
    var isMarkdown: Bool { language?.isMarkdown ?? false }
    var hasPreview: Bool { language?.capabilities.contains(.resourcePreview) ?? false }
    var hasOutline: Bool { external == nil && language?.capabilities.contains(.fileOutline) == true }

    /// Whether the names in the file can be followed. Java libraries are indexed with the workspace, and the native
    /// library follows C# anywhere. Other external files are opened on their own.
    var hasIndexedNames: Bool { external == nil || language?.id == .java || isCSharp }
}

/// Where code outside the workspace came from, for the header above it.
struct ExternalCode: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case original
        case template
        case interface
        case decompiled
        case signatures(Withheld?)
    }

    /// Why signatures are shown where decompiled code might have been.
    enum Withheld: String, Decodable, Sendable {
        case license
        case marked
        case declined
    }

    let kind: Kind
    /// The assembly, module or distribution, with its license where one is known.
    let library: String
    let version: String

    var title: String {
        switch kind {
        case .original: "Original source"
        case .template: "Source template"
        case .interface: "Interface (stub)"
        case .decompiled: "Decompiled"
        case .signatures(.license): "Signatures only · not open source"
        case .signatures(.marked): "Signatures only · author opted out"
        case .signatures(.declined): "Signatures only · decompiling off"
        case .signatures(nil): "Signatures only"
        }
    }

    init(_ release: JavaRelease) {
        kind = .original
        library = release.module
        version = release.version
    }

    init(_ location: LibraryLocation) {
        kind = switch location.kind {
        case .source: .original
        case .template: .template
        case .interface: .interface
        }
        library = "\(location.packageName) (\(location.license))"
        version = [location.version, location.note].compactMap { $0 }.joined(separator: " · ")
    }
}

/// As the native C# library describes it.
extension ExternalCode: Decodable {
    private enum CodingKeys: String, CodingKey {
        case kind, assembly, version, reason
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let name = try container.decode(String.self, forKey: .kind)
        switch name {
        case "original": kind = .original
        case "decompiled": kind = .decompiled
        case "signatures": kind = .signatures(try container.decodeIfPresent(Withheld.self, forKey: .reason))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: container, debugDescription: "Unknown kind \(name)")
        }
        library = try container.decode(String.self, forKey: .assembly)
        version = try container.decode(String.self, forKey: .version)
    }
}
