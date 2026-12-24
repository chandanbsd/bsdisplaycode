import Foundation

/// The formats the reader knows, and the rules for which files of a project it shows.
public struct LanguageRegistry: Sendable {
    private let byID: [LanguageID: LanguageDescriptor]
    private let byExactName: [String: LanguageDescriptor]
    private let byExtension: [String: LanguageDescriptor]

    /// When two descriptors claim the same name or extension, the earlier one wins.
    public init(descriptors: [LanguageDescriptor]) {
        func table<Key: Hashable>(_ keys: (LanguageDescriptor) -> some Sequence<Key>) -> [Key: LanguageDescriptor] {
            let entries = descriptors.flatMap { descriptor in keys(descriptor).map { ($0, descriptor) } }
            return Dictionary(entries, uniquingKeysWith: { first, _ in first })
        }
        byID = table { [$0.id] }
        byExactName = table(\.exactFileNames)
        byExtension = table(\.fileExtensions)
    }

    public func descriptor(for id: LanguageID) -> LanguageDescriptor? {
        byID[id]
    }

    public func descriptor(forPath path: String) -> LanguageDescriptor? {
        let path = path.lowercased()
        let name = (path as NSString).lastPathComponent
        switch name {
        // These names mean something only inside the Apple bundle they belong to.
        case "contents": return path.contains(".xcdatamodel/") ? byID[.coreDataModel] : nil
        case "contents.json": return path.contains(".xcassets/") ? byID[.assetCatalog] : byID[.json]
        default: return byExactName[name] ?? byExtension[(name as NSString).pathExtension]
        }
    }
}

// MARK: - Workspace files

extension LanguageRegistry {
    /// Folders of build output and installed packages, which hold nothing a reader opens.
    private static let skippedDirectoryNames: Set<String> = ["bin", "obj", "node_modules", "__pycache__"]

    /// Folders that iPadOS treats as single documents and that hold project files worth reading.
    private static let readablePackageExtensions: Set<String> = [
        "xcodeproj", "xcworkspace", "xcassets", "imageset", "colorset", "appiconset", "symbolset",
        "xcdatamodeld", "xcdatamodel", "lproj",
    ]

    static let assetImageExtensions: Set<String> = ["png", "jpg", "jpeg", "pdf", "svg"]

    /// Whether to look inside a directory, by its path in the workspace. `isPackage` is what the file system says
    /// about it.
    public static func shouldEnterDirectory(at path: String, isPackage: Bool) -> Bool {
        let name = (path as NSString).lastPathComponent
        // Cargo keeps the source of a package's programs in `src/bin`.
        let isRustPrograms = path == "src/bin" || path.hasSuffix("/src/bin")
        guard !name.hasPrefix("."), isRustPrograms || !skippedDirectoryNames.contains(name) else { return false }
        return !isPackage || readablePackageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Whether a file is listed in the workspace. A hidden file is listed only when its exact name is known,
    /// such as `.python-version`.
    public func isReadable(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name.hasPrefix("."), byExactName[name] == nil { return false }
        return descriptor(forPath: path) != nil
    }

    /// Whether a Git snapshot keeps a file: everything readable, the assemblies C# analysis refers to, and
    /// the images that asset previews show.
    public func shouldExport(path: String) -> Bool {
        if isReadable(path: path) { return true }
        let fileExtension = (path as NSString).pathExtension.lowercased()
        return fileExtension == "dll"
            || (path.lowercased().contains(".xcassets/") && Self.assetImageExtensions.contains(fileExtension))
    }
}
