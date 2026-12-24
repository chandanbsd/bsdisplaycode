import Foundation

/// The formats the reader knows, and the rules for which files of a project it shows.
public struct LanguageRegistry: Sendable {
    private let byID: [LanguageID: LanguageDescriptor]
    private let byExactName: [String: LanguageDescriptor]
    private let byStem: [String: LanguageDescriptor]
    private let byExtension: [String: LanguageDescriptor]
    /// The place of each format in the list, by which one goes before another.
    private let order: [LanguageID: Int]

    /// When two descriptors claim the same name or extension, the earlier one wins.
    public init(descriptors: [LanguageDescriptor]) {
        func table<Key: Hashable>(_ keys: (LanguageDescriptor) -> some Sequence<Key>) -> [Key: LanguageDescriptor] {
            let entries = descriptors.flatMap { descriptor in keys(descriptor).map { ($0, descriptor) } }
            return Dictionary(entries, uniquingKeysWith: { first, _ in first })
        }
        byID = table { [$0.id] }
        byExactName = table(\.exactFileNames)
        byStem = table(\.fileNameStems)
        order = Dictionary(descriptors.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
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
        // Python's lists of packages share their extension with ordinary text.
        case _ where PythonProjectParsers.isRequirementsFile(path: path): return byID[.requirements]
        default: return byExactName[name] ?? descriptor(forPartOf: name)
        }
    }

    /// By how the name starts or by its extension: `Dockerfile.dev` and `api.dockerfile`, but not `Dockerfile.md`.
    private func descriptor(forPartOf name: String) -> LanguageDescriptor? {
        // A hidden file's name starts with a dot that ends nothing.
        let end = name.dropFirst().firstIndex { $0 == "." || $0 == "-" } ?? name.endIndex
        let found = [byStem[String(name[..<end])], byExtension[(name as NSString).pathExtension]].compactMap { $0 }
        return found.min { order[$0.id, default: 0] < order[$1.id, default: 0] }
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

    /// Hidden folders in which projects keep configuration that people write.
    private static let configurationFolders: Set<String> = [
        ".buildkite", ".cargo", ".circleci", ".config", ".containers", ".devcontainer", ".docker", ".forgejo", ".gitea", ".github",
        ".gitlab", ".husky", ".mvn", ".vscode", ".woodpecker",
    ]

    static let assetImageExtensions: Set<String> = ["png", "jpg", "jpeg", "pdf", "svg"]

    /// Whether to look inside a directory, by its path in the workspace. `isPackage` is what the file system says
    /// about it.
    public static func shouldEnterDirectory(at path: String, isPackage: Bool) -> Bool {
        let name = (path as NSString).lastPathComponent
        // Cargo keeps the source of a package's programs in `src/bin`.
        let isRustPrograms = path == "src/bin" || path.hasSuffix("/src/bin")
        guard !name.hasPrefix(".") || configurationFolders.contains(name), isRustPrograms || !skippedDirectoryNames.contains(name) else { return false }
        return !isPackage || readablePackageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    /// Files that are no text, though how they start does not always say so. Leaving them out by name also saves
    /// reading them.
    private static let binaryExtensions: Set<String> = [
        "7z", "a", "aac", "aar", "aiff", "apk", "avi", "avif", "bmp", "bz2", "class", "dll", "dmg", "doc", "docx", "dylib",
        "ear", "eot", "exe", "flac", "gem", "gif", "gz", "heic", "icns", "ico", "ipa", "iso", "jar", "jpeg", "jpg", "lib",
        "m4a", "mkv", "mov", "mp3", "mp4", "msi", "node", "nupkg", "o", "odt", "ogg", "otf", "pdb", "pdf", "png", "ppt", "pptx",
        "psd", "pyc", "rar", "rlib", "rtf", "so", "sqlite", "sqlite3", "tar", "tgz", "tif", "tiff", "ttc", "ttf", "wasm", "wav",
        "webm", "webp", "whl", "woff", "woff2", "xls", "xlsx", "xz", "zip", "zst",
    ]

    /// Files that the system and Git keep for themselves.
    private static let ignoredFileNames: Set<String> = [".ds_store", ".git"]

    /// Whether a file is listed in the workspace.
    public func visibility(ofPath path: String) -> FileVisibility {
        let name = (path as NSString).lastPathComponent.lowercased()
        if Self.ignoredFileNames.contains(name) || Self.isAssetImage(path) { return .hidden }
        // macOS keeps data about `app.swift` in `._app.swift`, so a hidden file is known by its whole name only.
        if let known = descriptor(forPath: path), !name.hasPrefix(".") || known.exactFileNames.contains(name) {
            // Units have everyday words for extensions, and `disk.image` can be anything.
            return known.id == .unitFile ? .shownIfText : .shown
        }
        return Self.binaryExtensions.contains((name as NSString).pathExtension) ? .hidden : .shownIfText
    }

    /// Whether a Git snapshot keeps a file: everything that is listed, the assemblies C# analysis refers to, and
    /// the images that asset previews show.
    public func exportVisibility(ofPath path: String) -> FileVisibility {
        if (path as NSString).pathExtension.lowercased() == "dll" || Self.isAssetImage(path) { return .shown }
        let visibility = visibility(ofPath: path)
        // The folder list leaves these out when it reads the snapshot, so they would only take up space.
        let isEntered = WorkspacePath.ancestors(of: path).dropLast().allSatisfy {
            Self.shouldEnterDirectory(at: $0, isPackage: false)
        }
        return visibility == .shownIfText && !isEntered ? .hidden : visibility
    }

    /// An image in an asset catalog, which is shown by the preview of its asset.
    private static func isAssetImage(_ path: String) -> Bool {
        path.lowercased().contains(".xcassets/") && assetImageExtensions.contains((path as NSString).pathExtension.lowercased())
    }
}
