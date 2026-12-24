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
    public static let yaml = LanguageID("yaml")
    public static let dockerfile = LanguageID("dockerfile")
    public static let unitFile = LanguageID("unit-file")
    public static let environment = LanguageID("environment")
    public static let properties = LanguageID("properties")
    public static let ignoreList = LanguageID("ignore-list")
    public static let serverConfig = LanguageID("server-config")
    public static let hcl = LanguageID("hcl")
    public static let shell = LanguageID("shell")
    public static let makefile = LanguageID("makefile")
    public static let toolVersions = LanguageID("tool-versions")
    public static let text = LanguageID("text")
    public static let requirements = LanguageID("requirements")
    public static let ini = LanguageID("ini")
    public static let pythonVersion = LanguageID("python-version")
    public static let rust = LanguageID("rust")
    public static let rustToolchain = LanguageID("rust-toolchain")
    public static let go = LanguageID("go")
    public static let goModule = LanguageID("go-module")
    public static let goChecksums = LanguageID("go-checksums")
    public static let goVersion = LanguageID("go-version")
    public static let lua = LanguageID("lua")
    public static let elixir = LanguageID("elixir")
    /// HEEx pages, in which braces hold code.
    public static let elixirTemplate = LanguageID("elixir-template")
    /// EEx files of any kind, in which only `<% %>` does.
    public static let eex = LanguageID("eex")
    public static let template = LanguageID("template")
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
    public static let html = LanguageID("html")
}

/// What the reader offers for a format beyond showing its text.
public struct LanguageCapabilities: OptionSet, Hashable, Sendable {
    public let rawValue: UInt32

    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    public static let fileOutline = LanguageCapabilities(rawValue: 1 << 0)
    public static let resourcePreview = LanguageCapabilities(rawValue: 1 << 1)
    public static let markdownRendering = LanguageCapabilities(rawValue: 1 << 2)
}

/// A file format the reader shows: how to recognise it, its icon, and what the reader offers for it.
public struct LanguageDescriptor: Identifiable, Hashable, Sendable {
    public let id: LanguageID
    /// Lowercase, without the dot.
    public let fileExtensions: Set<String>
    /// Lowercase file names that identify the format whatever their extension.
    public let exactFileNames: Set<String>
    /// Lowercase names that identify the format alone or with more after them, as in `Dockerfile.dev`.
    public let fileNameStems: Set<String>
    /// The SF Symbol shown beside the file.
    public let symbolImageName: String
    public let capabilities: LanguageCapabilities

    public init(
        id: LanguageID,
        fileExtensions: Set<String> = [],
        exactFileNames: Set<String> = [],
        fileNameStems: Set<String> = [],
        symbolImageName: String = "chevron.left.forwardslash.chevron.right",
        capabilities: LanguageCapabilities = []
    ) {
        self.id = id
        self.fileExtensions = Set(fileExtensions.map { $0.lowercased() })
        self.exactFileNames = Set(exactFileNames.map { $0.lowercased() })
        self.fileNameStems = Set(fileNameStems.map { $0.lowercased() })
        self.symbolImageName = symbolImageName
        self.capabilities = capabilities
    }

    public var isMarkdown: Bool { capabilities.contains(.markdownRendering) }
}
