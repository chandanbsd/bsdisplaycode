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

/// Aggregated Apple project overview exposed in the sidebar and navigation layers.
public struct AppleProjectSummary: Hashable, Sendable {
    public let xcodeProjects: [XcodeProjectInfo]
    public let workspaceReferences: [String]
    public let schemes: [String]
    public let swiftPackages: [SwiftPackageManifestInfo]
    public let packagePins: [SwiftPackagePin]
    public let cocoaPods: [CocoaPodDependency]
    public let xcconfigs: [XCConfigInfo]

    public init(
        xcodeProjects: [XcodeProjectInfo] = [],
        workspaceReferences: [String] = [],
        schemes: [String] = [],
        swiftPackages: [SwiftPackageManifestInfo] = [],
        packagePins: [SwiftPackagePin] = [],
        cocoaPods: [CocoaPodDependency] = [],
        xcconfigs: [XCConfigInfo] = []
    ) {
        self.xcodeProjects = xcodeProjects
        self.workspaceReferences = workspaceReferences
        self.schemes = schemes
        self.swiftPackages = swiftPackages
        self.packagePins = packagePins
        self.cocoaPods = cocoaPods
        self.xcconfigs = xcconfigs
    }

    public var isEmpty: Bool {
        xcodeProjects.isEmpty
            && workspaceReferences.isEmpty
            && schemes.isEmpty
            && swiftPackages.isEmpty
            && packagePins.isEmpty
            && cocoaPods.isEmpty
            && xcconfigs.isEmpty
    }
}
