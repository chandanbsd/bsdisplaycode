import Foundation

/// Stable identifier for a recognized language, project manifest, configuration, or resource format.
/// Backed by a string so new languages and community descriptors can be added without breaking callers.
public struct LanguageID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public init(_ rawValue: String) {
        self.rawValue = rawValue
    }

    public var description: String { rawValue }

    public static let csharp = LanguageID("csharp")
    public static let markdown = LanguageID("markdown")
    public static let maven = LanguageID("maven")
    public static let gradle = LanguageID("gradle")
    public static let javaResource = LanguageID("java-resource")
    public static let java = LanguageID("java")
    public static let swift = LanguageID("swift")
    public static let python = LanguageID("python")
    public static let toml = LanguageID("toml")
    public static let lockfile = LanguageID("lockfile")
    public static let text = LanguageID("text")
    public static let ini = LanguageID("ini")
    public static let pythonVersion = LanguageID("python-version")
    public static let objectiveC = LanguageID("objective-c")
    public static let objectiveCpp = LanguageID("objective-cpp")
    public static let c = LanguageID("c")
    public static let cpp = LanguageID("cpp")
    public static let metal = LanguageID("metal")
    public static let xcodeProject = LanguageID("xcode-project")
    public static let xcodeWorkspace = LanguageID("xcode-workspace")
    public static let xcodeScheme = LanguageID("xcode-scheme")
    public static let xcconfig = LanguageID("xcconfig")
    public static let swiftPackageResolved = LanguageID("swift-package-resolved")
    public static let plist = LanguageID("plist")
    public static let entitlements = LanguageID("entitlements")
    public static let privacyManifest = LanguageID("privacy-manifest")
    public static let stringCatalog = LanguageID("string-catalog")
    public static let strings = LanguageID("strings")
    public static let stringsDict = LanguageID("stringsdict")
    public static let storyboard = LanguageID("storyboard")
    public static let xib = LanguageID("xib")
    public static let coreDataModel = LanguageID("core-data-model")
    public static let assetCatalog = LanguageID("asset-catalog")
    public static let podfile = LanguageID("podfile")
    public static let podspec = LanguageID("podspec")
    public static let csharpProject = LanguageID("csharp-project")
    public static let json = LanguageID("json")
    public static let xml = LanguageID("xml")
    public static let plainText = LanguageID("plain-text")
}

/// Independently selectable intelligence capabilities for a language or file format.
public struct LanguageCapabilities: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let syntaxHighlighting = LanguageCapabilities(rawValue: 1 << 0)
    public static let fileOutline = LanguageCapabilities(rawValue: 1 << 1)
    public static let symbolSearch = LanguageCapabilities(rawValue: 1 << 2)
    public static let definition = LanguageCapabilities(rawValue: 1 << 3)
    public static let references = LanguageCapabilities(rawValue: 1 << 4)
    public static let typeHierarchy = LanguageCapabilities(rawValue: 1 << 5)
    public static let callHierarchy = LanguageCapabilities(rawValue: 1 << 6)
    public static let projectDiscovery = LanguageCapabilities(rawValue: 1 << 7)
    public static let dependencyNavigation = LanguageCapabilities(rawValue: 1 << 8)
    public static let frameworkConventions = LanguageCapabilities(rawValue: 1 << 9)
    public static let documentation = LanguageCapabilities(rawValue: 1 << 10)
    public static let resourcePreview = LanguageCapabilities(rawValue: 1 << 11)
    public static let markdownRendering = LanguageCapabilities(rawValue: 1 << 12)
}

/// Broad role a recognized file plays inside a repository.
public enum FileKind: String, Hashable, Codable, Sendable {
    case source
    case documentation
    case project
    case configuration
    case resource
}

/// Declarative metadata describing a supported file format and its available capabilities.
public struct LanguageDescriptor: Identifiable, Hashable, Sendable {
    public let id: LanguageID
    public let displayName: String
    public let kind: FileKind
    public let fileExtensions: Set<String>
    public let exactFileNames: Set<String>
    public let symbolImageName: String
    public let capabilities: LanguageCapabilities

    public init(
        id: LanguageID,
        displayName: String,
        kind: FileKind,
        fileExtensions: Set<String> = [],
        exactFileNames: Set<String> = [],
        symbolImageName: String = "chevron.left.forwardslash.chevron.right",
        capabilities: LanguageCapabilities = []
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.fileExtensions = Set(fileExtensions.map { $0.lowercased() })
        self.exactFileNames = Set(exactFileNames.map { $0.lowercased() })
        self.symbolImageName = symbolImageName
        self.capabilities = capabilities
    }

    public func matches(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent.lowercased()
        if exactFileNames.contains(name) { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && fileExtensions.contains(ext)
    }

    public var isMarkdown: Bool {
        capabilities.contains(.markdownRendering)
    }

    public var isCodeView: Bool {
        !isMarkdown
    }
}

/// A syntax-highlighted token span matching the theme roles defined in baseline/design-system.
public struct SourceHighlightSpan: Codable, Hashable, Sendable {
    public let offset: Int
    public let length: Int
    public let kind: String
    public let link: Bool?

    public init(offset: Int, length: Int, kind: String, link: Bool? = nil) {
        self.offset = offset
        self.length = length
        self.kind = kind
        self.link = link
    }
}

/// Contract implemented by language providers. Capabilities are opt-in so a language can
/// provide highlighting and outlines before full cross-file resolution is available.
public protocol LanguageProvider: Sendable {
    var descriptor: LanguageDescriptor { get }
    func highlight(source: String, path: String) -> [SourceHighlightSpan]
    func index(source: String, path: String, contentHash: String) -> FileIndexSnapshot
}

public extension LanguageProvider {
    func highlight(source: String, path: String) -> [SourceHighlightSpan] { [] }
}
