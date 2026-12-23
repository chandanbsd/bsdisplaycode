import Foundation

public enum AppleTargetRole: String, Hashable, Codable, Sendable {
    case application
    case appExtension
    case unitTest
    case uiTest
    case framework
    case library
    case commandLineTool
    case other
}

public struct AppleTargetInfo: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let productType: String
    public let role: AppleTargetRole
    public let dependencies: [String]
    public let packageProducts: [String]

    public init(
        id: String,
        name: String,
        productType: String,
        role: AppleTargetRole,
        dependencies: [String] = [],
        packageProducts: [String] = []
    ) {
        self.id = id
        self.name = name
        self.productType = productType
        self.role = role
        self.dependencies = dependencies
        self.packageProducts = packageProducts
    }
}

public struct XcodeBuildConfigurationInfo: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let settings: [String: String]

    public init(id: String, name: String, settings: [String: String]) {
        self.id = id
        self.name = name
        self.settings = settings
    }
}

public struct XcodeProjectInfo: Hashable, Codable, Sendable {
    public let filePath: String
    public let targets: [AppleTargetInfo]
    public let configurations: [XcodeBuildConfigurationInfo]

    public init(
        filePath: String,
        targets: [AppleTargetInfo],
        configurations: [XcodeBuildConfigurationInfo]
    ) {
        self.filePath = filePath
        self.targets = targets
        self.configurations = configurations
    }
}

public struct XCConfigInfo: Hashable, Codable, Sendable {
    public let filePath: String
    public let includes: [String]
    public let settings: [String: String]

    public init(filePath: String, includes: [String], settings: [String: String]) {
        self.filePath = filePath
        self.includes = includes
        self.settings = settings
    }
}

public struct SwiftPackagePin: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let identity: String
    public let location: String
    public let version: String?
    public let branch: String?
    public let revision: String?

    public init(
        identity: String,
        location: String,
        version: String? = nil,
        branch: String? = nil,
        revision: String? = nil
    ) {
        self.id = identity
        self.identity = identity
        self.location = location
        self.version = version
        self.branch = branch
        self.revision = revision
    }
}

public struct SwiftPackageManifestInfo: Hashable, Codable, Sendable {
    public let filePath: String
    public let name: String?
    public let products: [String]
    public let targets: [String]
    public let dependencies: [String]

    public init(
        filePath: String,
        name: String? = nil,
        products: [String] = [],
        targets: [String] = [],
        dependencies: [String] = []
    ) {
        self.filePath = filePath
        self.name = name
        self.products = products
        self.targets = targets
        self.dependencies = dependencies
    }
}

public struct CocoaPodDependency: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let name: String
    public let version: String?
    public let target: String?

    public init(name: String, version: String? = nil, target: String? = nil) {
        self.id = "\(target ?? ""):\(name)"
        self.name = name
        self.version = version
        self.target = target
    }
}

public struct AppleColorComponent: Hashable, Codable, Sendable {
    public let red: Double
    public let green: Double
    public let blue: Double
    public let alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

public struct AppleAssetInfo: Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case imageSet
        case colorSet
        case appIconSet
        case other
    }

    public let filePath: String
    public let name: String
    public let kind: Kind
    public let imageFiles: [String]
    public let colors: [AppleColorComponent]

    public init(
        filePath: String,
        name: String,
        kind: Kind,
        imageFiles: [String] = [],
        colors: [AppleColorComponent] = []
    ) {
        self.filePath = filePath
        self.name = name
        self.kind = kind
        self.imageFiles = imageFiles
        self.colors = colors
    }
}

public struct LocalizationEntry: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let key: String
    public let translations: [String: String]

    public init(key: String, translations: [String: String]) {
        self.id = key
        self.key = key
        self.translations = translations
    }
}

/// The Xcode, Swift package and CocoaPods projects in a workspace.
public struct AppleProjectSummary: Hashable, Sendable {
    public private(set) var xcodeProjects: [XcodeProjectInfo] = []
    public private(set) var workspaceReferences: [String] = []
    public private(set) var schemes: [String] = []
    public private(set) var swiftPackages: [SwiftPackageManifestInfo] = []
    public private(set) var packagePins: [SwiftPackagePin] = []
    public private(set) var cocoaPods: [CocoaPodDependency] = []
    public private(set) var xcconfigs: [XCConfigInfo] = []

    public init() {}

    public var isEmpty: Bool { self == AppleProjectSummary() }

    static func reads(_ language: LanguageID, at path: String) -> Bool {
        switch language {
        case .xcodeProject, .xcodeWorkspace, .xcodeScheme, .xcconfig, .swiftPackageResolved: true
        case .podfile: fileName(path) == "podfile"
        case .swift: fileName(path) == "package.swift"
        default: false
        }
    }

    /// Adds what a manifest says. A file that is not an Apple manifest adds nothing.
    mutating func read(_ text: String, at path: String, as language: LanguageID) {
        guard Self.reads(language, at: path) else { return }
        switch language {
        case .xcodeProject: xcodeProjects.append(AppleProjectParsers.parsePBXProj(text, filePath: path))
        case .xcodeWorkspace: insert(AppleProjectParsers.parseWorkspaceData(text), into: &workspaceReferences)
        case .xcodeScheme: insert([AppleProjectParsers.parseSchemeName(fromPath: path)], into: &schemes)
        case .xcconfig: xcconfigs.append(AppleProjectParsers.parseXCConfig(text, filePath: path))
        case .swiftPackageResolved: packagePins += AppleProjectParsers.parsePackageResolved(Data(text.utf8))
        case .podfile: cocoaPods += AppleProjectParsers.parsePodfile(text)
        case .swift: swiftPackages.append(AppleProjectParsers.parsePackageSwift(text, filePath: path))
        default: break
        }
    }

    private func insert(_ names: [String], into list: inout [String]) {
        list = Set(list).union(names).sorted()
    }

    private static func fileName(_ path: String) -> String { (path as NSString).lastPathComponent.lowercased() }
}
