import Foundation
import ReaderIntelligence

final class FolderAccess: @unchecked Sendable {
    let url: URL
    private let accessed: Bool

    init(_ url: URL) {
        self.url = url
        accessed = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if accessed {
            url.stopAccessingSecurityScopedResource()
        }
    }
}

// Code from .NET, ASP.NET Core or a package, shown from a file in the package cache.
struct ExternalCode: Decodable, Hashable, Sendable {
    let kind: String
    let assembly: String
    let version: String
    // Why signatures are shown where decompiled code might have been.
    let reason: String?

    var title: String {
        switch kind {
        case "template": "Source template"
        case "original": "Original source"
        case "decompiled": "Decompiled"
        case "python-source": "Source"
        case "python-interface": "Interface (stub)"
        default:
            switch reason {
            case "license": "Signatures only · not open source"
            case "marked": "Signatures only · author opted out"
            case "declined": "Signatures only · decompiling off"
            default: "Signatures only"
            }
        }
    }
}

struct SourceFile: Identifiable, Hashable, Sendable {
    // Relative to the workspace, or absolute for external code.
    let path: String
    var external: ExternalCode?

    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var language: LanguageDescriptor? { LanguageRegistry.builtIn.descriptor(forPath: path) }
    var isCSharp: Bool { language?.id == .csharp }
    var isMarkdown: Bool { language?.isMarkdown ?? false }
    var isCodeView: Bool { !isMarkdown }
}

struct FileNode: Identifiable {
    let id: String
    let name: String
    let file: SourceFile?
    let children: [FileNode]?

    static func tree(_ files: [SourceFile], parent: String = "") -> [FileNode] {
        var byFolder: [String: [SourceFile]] = [:]
        var leaves: [FileNode] = []
        let prefixCount = parent.isEmpty ? 0 : parent.count + 1

        for file in files {
            let relative = file.path.dropFirst(prefixCount)
            if let separator = relative.firstIndex(of: "/") {
                byFolder[String(relative[..<separator]), default: []].append(file)
            } else {
                leaves.append(FileNode(id: file.path, name: file.name, file: file, children: nil))
            }
        }

        func ordered(_ a: String, _ b: String) -> Bool {
            a.localizedStandardCompare(b) == .orderedAscending
        }

        return byFolder.keys.sorted(by: ordered).map { folder in
            let path = parent.isEmpty ? folder : parent + "/" + folder
            return FileNode(id: path, name: folder, file: nil, children: tree(byFolder[folder] ?? [], parent: path))
        } + leaves.sorted { ordered($0.name, $1.name) }
    }
}

struct SourceWorkspace: Sendable {
    enum Origin: Sendable {
        case folder(FolderAccess)
        case repository(SavedRepository)
    }

    let root: URL
    let origin: Origin
    let files: [SourceFile]

    var name: String { repository?.name ?? root.lastPathComponent }

    var repository: SavedRepository? {
        if case .repository(let saved) = origin { return saved }
        return nil
    }

    var firstFile: SourceFile? {
        files.first { $0.path.lowercased() == "readme.md" } ?? files.first
    }

    static func read(_ root: URL, origin: Origin, registry: LanguageRegistry = .builtIn) throws -> Self {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey]
        guard let contents = FileManager.default.enumerator(
            at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else {
            throw ReaderError.message("This folder could not be opened.")
        }

        let prefix = root.standardizedFileURL.path + "/"
        var files: [SourceFile] = []

        for case let item as URL in contents {
            guard let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
            if values.isSymbolicLink == true {
                contents.skipDescendants()
                continue
            }
            if values.isDirectory == true {
                let dirName = item.lastPathComponent
                if LanguageRegistry.excludedDirectoryNames.contains(dirName) {
                    contents.skipDescendants()
                    continue
                }
                if values.isPackage == true && !LanguageRegistry.isReadablePackage(name: dirName) {
                    contents.skipDescendants()
                    continue
                }
                continue
            }
            if values.isRegularFile == true, item.standardizedFileURL.path.hasPrefix(prefix) {
                let relative = String(item.standardizedFileURL.path.dropFirst(prefix.count))
                if registry.isReadableWorkspaceFile(relativePath: relative) {
                    files.append(SourceFile(path: relative))
                }
            }
        }

        return Self(root: root, origin: origin, files: files.sorted {
            $0.path.localizedStandardCompare($1.path) == .orderedAscending
        })
    }

    func url(of file: SourceFile) -> URL {
        file.external == nil ? root.appending(path: file.path) : URL(filePath: file.path)
    }

    func text(of file: SourceFile) throws -> String {
        let url = url(of: file)
        let data = try Data(contentsOf: url)
        if data.starts(with: "bplist".utf8),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            return String(decoding: xml, as: UTF8.self)
        }
        let signatures: [([UInt8], String.Encoding)] = [
            ([0xFF, 0xFE, 0x00, 0x00], .utf32LittleEndian), ([0x00, 0x00, 0xFE, 0xFF], .utf32BigEndian),
            ([0xFF, 0xFE], .utf16LittleEndian), ([0xFE, 0xFF], .utf16BigEndian), ([0xEF, 0xBB, 0xBF], .utf8),
        ]
        if let (signature, encoding) = signatures.first(where: { data.starts(with: $0.0) }) {
            let contents = data.dropFirst(signature.count)
            return String(data: contents, encoding: encoding) ?? String(decoding: contents, as: UTF8.self)
        }
        return String(decoding: data, as: UTF8.self)
    }
}
