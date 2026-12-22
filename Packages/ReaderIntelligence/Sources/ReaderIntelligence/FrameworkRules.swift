import Foundation

/// Identifies a framework rule pack (built-in, community, or user-imported).
public enum FrameworkRuleOrigin: String, Hashable, Codable, Sendable {
    case builtIn
    case community
    case userImported
}

/// Safe literal transform applied when turning a captured string argument into a relative path.
public enum ValueTransform: String, Hashable, Codable, Sendable {
    case identity
    case dotsToSlashes
    case lowercase
    case uppercase
}

/// Declarative mapping from a source call/attribute pattern to workspace resource or source paths.
/// Pure data only: no scripts, no network access, no executable plugins.
public struct FrameworkConventionRule: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let description: String
    public let languages: [LanguageID]
    /// Literal call prefix such as `Image`, `Color`, `render`, or `view`.
    public let callName: String
    /// Optional 0-based named parameter label (e.g. `named` for `UIImage(named:)` or `localized` for `String(localized:)`).
    public let argumentLabel: String?
    /// Relative workspace path templates using `{value}` (e.g. `views/{value}.html` or `**/*.xcassets/{value}.imageset/Contents.json`).
    public let targetPatterns: [String]
    public let transforms: [ValueTransform]
    public let destinationKind: DestinationKind

    public init(
        id: String,
        description: String,
        languages: [LanguageID],
        callName: String,
        argumentLabel: String? = nil,
        targetPatterns: [String],
        transforms: [ValueTransform] = [.identity],
        destinationKind: DestinationKind = .resource
    ) {
        self.id = id
        self.description = description
        self.languages = languages
        self.callName = callName
        self.argumentLabel = argumentLabel
        self.targetPatterns = targetPatterns
        self.transforms = transforms
        self.destinationKind = destinationKind
    }
}

/// Detection criteria used to recognize which frameworks are active inside a workspace.
public struct FrameworkDetection: Hashable, Codable, Sendable {
    public let fileNames: [String]
    public let pathSuffixes: [String]
    public let importNames: [String]

    public init(
        fileNames: [String] = [],
        pathSuffixes: [String] = [],
        importNames: [String] = []
    ) {
        self.fileNames = fileNames
        self.pathSuffixes = pathSuffixes
        self.importNames = importNames
    }
}

/// A versioned, data-only collection of framework conventions.
public struct FrameworkRulePack: Identifiable, Hashable, Codable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let id: String
    public let displayName: String
    public let origin: FrameworkRuleOrigin
    public let license: String?
    public let detection: FrameworkDetection
    public let rules: [FrameworkConventionRule]

    public init(
        schemaVersion: Int = currentSchemaVersion,
        id: String,
        displayName: String,
        origin: FrameworkRuleOrigin = .builtIn,
        license: String? = nil,
        detection: FrameworkDetection = FrameworkDetection(),
        rules: [FrameworkConventionRule]
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.displayName = displayName
        self.origin = origin
        self.license = license
        self.detection = detection
        self.rules = rules
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        self.id = try container.decode(String.self, forKey: .id)
        self.displayName = try container.decode(String.self, forKey: .displayName)
        self.origin = try container.decodeIfPresent(FrameworkRuleOrigin.self, forKey: .origin) ?? .userImported
        self.license = try container.decodeIfPresent(String.self, forKey: .license)
        self.detection = try container.decodeIfPresent(FrameworkDetection.self, forKey: .detection) ?? FrameworkDetection()
        self.rules = try container.decode([FrameworkConventionRule].self, forKey: .rules)
    }
}

/// Validation failure returned when importing or registering a malformed or unsafe rule pack.
public struct FrameworkRuleValidationError: Error, LocalizedError, Hashable, Sendable {
    public let message: String

    public init(_ message: String) {
        self.message = message
    }

    public var errorDescription: String? { message }
}
