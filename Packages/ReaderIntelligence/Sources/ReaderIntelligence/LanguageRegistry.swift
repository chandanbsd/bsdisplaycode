import Foundation

/// Central registry of supported languages, project files, and resource formats.
/// Used identically by Files folder enumeration and Git export rules so both origins
/// expose the same workspace contents.
public struct LanguageRegistry: Sendable {
    public let descriptors: [LanguageDescriptor]
    private let byID: [LanguageID: LanguageDescriptor]
    private let byExactName: [String: LanguageDescriptor]
    private let byExtension: [String: LanguageDescriptor]

    /// Directory extensions that macOS/iPadOS treat as packages but the reader must descend into
    /// to discover Xcode projects, schemes, asset catalogs, and Core Data models.
    public static let readablePackageExtensions: Set<String> = [
        "xcodeproj",
        "xcworkspace",
        "xcassets",
        "imageset",
        "colorset",
        "appiconset",
        "symbolset",
        "xcdatamodeld",
        "xcdatamodel",
        "lproj",
    ]

    /// Directories skipped during general workspace enumeration.
    public static let excludedDirectoryNames: Set<String> = [
        "bin",
        "obj",
        "node_modules",
        "__pycache__",
    ]

    public init(descriptors: [LanguageDescriptor]) {
        self.descriptors = descriptors
        var byID: [LanguageID: LanguageDescriptor] = [:]
        var byExactName: [String: LanguageDescriptor] = [:]
        var byExtension: [String: LanguageDescriptor] = [:]
        for descriptor in descriptors {
            byID[descriptor.id] = descriptor
            for name in descriptor.exactFileNames where byExactName[name] == nil {
                byExactName[name] = descriptor
            }
            for ext in descriptor.fileExtensions where byExtension[ext] == nil {
                byExtension[ext] = descriptor
            }
        }
        self.byID = byID
        self.byExactName = byExactName
        self.byExtension = byExtension
    }

    /// Native providers share one dispatch path for both rendering and indexing.
    public func provider(for id: LanguageID) -> (any LanguageProvider)? {
        switch id {
        case .java: return JavaLanguageProvider()
        case .swift: return SwiftLanguageProvider()
        case .python: return PythonLanguageProvider()
        case .objectiveC, .objectiveCpp, .c, .cpp, .metal: return CFamilyLanguageProvider(languageID: id)
        default: return nil
        }
    }

    public func descriptor(for id: LanguageID) -> LanguageDescriptor? {
        byID[id]
    }

    public func descriptor(forPath path: String) -> LanguageDescriptor? {
        let lower = path.lowercased()
        let name = (lower as NSString).lastPathComponent
        if name == "contents" {
            return lower.contains(".xcdatamodel/") ? byID[.coreDataModel] : nil
        }
        if name == "contents.json" {
            return lower.contains(".xcassets/") ? byID[.assetCatalog] : byID[.json]
        }
        if let exact = byExactName[name] { return exact }
        let ext = (name as NSString).pathExtension
        if !ext.isEmpty, let match = byExtension[ext] { return match }
        return nil
    }

    public func isReadableFile(path: String) -> Bool {
        descriptor(forPath: path) != nil
    }

    public func supports(_ capability: LanguageCapabilities, forPath path: String) -> Bool {
        descriptor(forPath: path)?.capabilities.contains(capability) ?? false
    }

    /// Extensions exposed to the reader across Files folders and Git snapshots.
    /// Does not include `.dll`, which Git still exports for C# semantic analysis.
    public var readableExtensions: Set<String> {
        Set(byExtension.keys)
    }

    public var readableExactFileNames: Set<String> {
        Set(byExactName.keys)
    }

    /// Git materializes the same readable files plus binary dependencies needed
    /// for Roslyn and asset previews. These binaries never become text pages.
    public func shouldExport(relativePath path: String) -> Bool {
        if isReadableWorkspaceFile(relativePath: path) { return true }
        let ext = (path as NSString).pathExtension.lowercased()
        if ext == "dll" { return true }
        return path.lowercased().contains(".xcassets/") && Self.assetImageExtensions.contains(ext)
    }

    static let assetImageExtensions: Set<String> = ["png", "jpg", "jpeg", "pdf", "svg"]

    public static let builtIn = LanguageRegistry(descriptors: [
        // Existing C# and Markdown support (powered by Roslyn and cmark-gfm).
        LanguageDescriptor(
            id: .csharp,
            displayName: "C#",
            kind: .source,
            fileExtensions: ["cs"],
            symbolImageName: "chevron.left.forwardslash.chevron.right",
            capabilities: [.syntaxHighlighting, .definition, .projectDiscovery, .dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .markdown,
            displayName: "Markdown",
            kind: .documentation,
            fileExtensions: ["md", "markdown"],
            symbolImageName: "doc.text",
            capabilities: [.markdownRendering, .documentation]
        ),
        LanguageDescriptor(
            id: .csharpProject,
            displayName: "MSBuild Project",
            kind: .project,
            fileExtensions: ["csproj", "props", "targets"],
            symbolImageName: "shippingbox",
            capabilities: [.projectDiscovery, .dependencyNavigation]
        ),

        LanguageDescriptor(
            id: .java, displayName: "Java", kind: .source, fileExtensions: ["java"],
            capabilities: [.syntaxHighlighting, .fileOutline, .symbolSearch, .definition, .references,
                           .typeHierarchy, .callHierarchy, .documentation, .frameworkConventions,
                           .projectDiscovery, .dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .maven, displayName: "Maven", kind: .project, exactFileNames: ["pom.xml"],
            symbolImageName: "shippingbox", capabilities: [.projectDiscovery, .dependencyNavigation, .syntaxHighlighting]
        ),
        LanguageDescriptor(
            id: .gradle, displayName: "Gradle", kind: .project, fileExtensions: ["gradle", "lockfile"],
            exactFileNames: ["build.gradle.kts", "settings.gradle.kts", "libs.versions.toml", "gradle.properties"],
            symbolImageName: "shippingbox", capabilities: [.projectDiscovery, .dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .javaResource, displayName: "Project resource", kind: .resource,
            fileExtensions: ["properties", "yaml", "yml", "sql", "jsp", "ftl", "xhtml"]
        ),

        // Milestone 1: Swift and Apple ecosystem.
        LanguageDescriptor(
            id: .swift,
            displayName: "Swift",
            kind: .source,
            fileExtensions: ["swift", "swiftinterface"],
            exactFileNames: ["Package.swift"],
            symbolImageName: "swift",
            capabilities: [
                .syntaxHighlighting,
                .fileOutline,
                .symbolSearch,
                .definition,
                .references,
                .typeHierarchy,
                .callHierarchy,
                .projectDiscovery,
                .dependencyNavigation,
                .frameworkConventions,
                .documentation,
            ]
        ),
        LanguageDescriptor(
            id: .objectiveC,
            displayName: "Objective-C",
            kind: .source,
            fileExtensions: ["m", "h"],
            symbolImageName: "chevron.left.forwardslash.chevron.right",
            capabilities: [.syntaxHighlighting, .fileOutline, .symbolSearch, .definition]
        ),
        LanguageDescriptor(
            id: .objectiveCpp,
            displayName: "Objective-C++",
            kind: .source,
            fileExtensions: ["mm"],
            symbolImageName: "chevron.left.forwardslash.chevron.right",
            capabilities: [.syntaxHighlighting, .fileOutline, .symbolSearch, .definition]
        ),
        LanguageDescriptor(
            id: .c,
            displayName: "C",
            kind: .source,
            fileExtensions: ["c"],
            symbolImageName: "chevron.left.forwardslash.chevron.right",
            capabilities: [.syntaxHighlighting, .fileOutline, .symbolSearch, .definition]
        ),
        LanguageDescriptor(
            id: .cpp,
            displayName: "C++",
            kind: .source,
            fileExtensions: ["cc", "cpp", "cxx", "hpp", "hxx", "hh"],
            symbolImageName: "chevron.left.forwardslash.chevron.right",
            capabilities: [.syntaxHighlighting, .fileOutline, .symbolSearch, .definition]
        ),
        LanguageDescriptor(
            id: .metal,
            displayName: "Metal",
            kind: .source,
            fileExtensions: ["metal"],
            symbolImageName: "square.stack.3d.up",
            capabilities: [.syntaxHighlighting]
        ),
        // Milestone 2: Python.
        LanguageDescriptor(
            id: .python,
            displayName: "Python",
            kind: .source,
            fileExtensions: ["py", "pyi", "pyw"],
            symbolImageName: "chevron.left.forwardslash.chevron.right",
            capabilities: [.syntaxHighlighting, .fileOutline, .symbolSearch, .documentation]
        ),
        LanguageDescriptor(
            id: .toml,
            displayName: "TOML",
            kind: .project,
            fileExtensions: ["toml"],
            symbolImageName: "gearshape",
            capabilities: [.syntaxHighlighting, .projectDiscovery, .dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .lockfile,
            displayName: "Lock File",
            kind: .configuration,
            fileExtensions: ["lock"],
            symbolImageName: "lock",
            capabilities: [.syntaxHighlighting, .dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .text,
            displayName: "Text",
            kind: .configuration,
            fileExtensions: ["txt"],
            symbolImageName: "doc.plaintext",
            capabilities: [.syntaxHighlighting, .dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .ini,
            displayName: "Configuration",
            kind: .configuration,
            fileExtensions: ["cfg", "ini"],
            symbolImageName: "gearshape",
            capabilities: [.syntaxHighlighting]
        ),
        LanguageDescriptor(
            id: .pythonVersion,
            displayName: "Python Version",
            kind: .configuration,
            exactFileNames: [".python-version"],
            symbolImageName: "gearshape",
            capabilities: [.projectDiscovery]
        ),
        LanguageDescriptor(
            id: .xcodeProject,
            displayName: "Xcode Project",
            kind: .project,
            fileExtensions: ["pbxproj"],
            symbolImageName: "hammer",
            capabilities: [.projectDiscovery, .dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .xcodeWorkspace,
            displayName: "Xcode Workspace",
            kind: .project,
            fileExtensions: ["xcworkspacedata"],
            symbolImageName: "hammer",
            capabilities: [.projectDiscovery]
        ),
        LanguageDescriptor(
            id: .xcodeScheme,
            displayName: "Xcode Scheme",
            kind: .configuration,
            fileExtensions: ["xcscheme"],
            symbolImageName: "slider.horizontal.3",
            capabilities: [.projectDiscovery]
        ),
        LanguageDescriptor(
            id: .xcconfig,
            displayName: "Build Configuration",
            kind: .configuration,
            fileExtensions: ["xcconfig"],
            symbolImageName: "gearshape",
            capabilities: [.projectDiscovery, .syntaxHighlighting]
        ),
        LanguageDescriptor(
            id: .swiftPackageResolved,
            displayName: "Swift Package Lockfile",
            kind: .configuration,
            exactFileNames: ["Package.resolved"],
            symbolImageName: "shippingbox",
            capabilities: [.dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .podfile,
            displayName: "CocoaPods",
            kind: .configuration,
            exactFileNames: ["Podfile", "Podfile.lock"],
            symbolImageName: "shippingbox",
            capabilities: [.dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .podspec,
            displayName: "Podspec",
            kind: .configuration,
            fileExtensions: ["podspec"],
            symbolImageName: "shippingbox",
            capabilities: [.dependencyNavigation]
        ),
        LanguageDescriptor(
            id: .privacyManifest,
            displayName: "Privacy Manifest",
            kind: .configuration,
            fileExtensions: ["xcprivacy"],
            symbolImageName: "hand.raised",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .entitlements,
            displayName: "Entitlements",
            kind: .configuration,
            fileExtensions: ["entitlements"],
            symbolImageName: "key",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .plist,
            displayName: "Property List",
            kind: .configuration,
            fileExtensions: ["plist"],
            symbolImageName: "list.bullet.rectangle",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .stringCatalog,
            displayName: "String Catalog",
            kind: .resource,
            fileExtensions: ["xcstrings"],
            symbolImageName: "globe",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .strings,
            displayName: "Localized Strings",
            kind: .resource,
            fileExtensions: ["strings"],
            symbolImageName: "globe",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .stringsDict,
            displayName: "Strings Dictionary",
            kind: .resource,
            fileExtensions: ["stringsdict"],
            symbolImageName: "globe",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .storyboard,
            displayName: "Storyboard",
            kind: .resource,
            fileExtensions: ["storyboard"],
            symbolImageName: "rectangle.3.group",
            capabilities: []
        ),
        LanguageDescriptor(
            id: .xib,
            displayName: "Interface Builder XIB",
            kind: .resource,
            fileExtensions: ["xib"],
            symbolImageName: "rectangle.3.group",
            capabilities: []
        ),
        LanguageDescriptor(
            id: .coreDataModel,
            displayName: "Core Data Model",
            kind: .resource,
            exactFileNames: ["contents"],
            symbolImageName: "cylinder.split.1x2",
            capabilities: []
        ),
        LanguageDescriptor(
            id: .assetCatalog,
            displayName: "Asset Catalog Metadata",
            kind: .resource,
            exactFileNames: ["Contents.json"],
            symbolImageName: "photo.on.rectangle",
            capabilities: [.resourcePreview]
        ),
        LanguageDescriptor(
            id: .json,
            displayName: "JSON",
            kind: .configuration,
            fileExtensions: ["json"],
            symbolImageName: "curlybraces",
            capabilities: [.syntaxHighlighting]
        ),
        LanguageDescriptor(
            id: .plainText,
            displayName: "HTML Template",
            kind: .resource,
            fileExtensions: ["html", "htm"],
            symbolImageName: "doc.text",
            capabilities: []
        ),
        LanguageDescriptor(
            id: .xml,
            displayName: "XML",
            kind: .configuration,
            fileExtensions: ["xml"],
            symbolImageName: "chevron.left.forwardslash.chevron.right",
            capabilities: [.syntaxHighlighting]
        ),
    ])

    /// Returns whether a directory URL (or path component) should be descended into even when
    /// the operating system treats it as a package bundle.
    public static func isReadablePackage(name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return readablePackageExtensions.contains(ext)
    }

    /// Returns whether a workspace-relative path should be exposed to the reader.
    /// Keeps `contents` scoped to Core Data models while letting `Contents.json` classify as
    /// `.assetCatalog` inside `.xcassets/` and `.json` elsewhere so Files and Git stay identical.
    public func isReadableWorkspaceFile(relativePath: String) -> Bool {
        descriptor(forPath: relativePath) != nil
    }
}
