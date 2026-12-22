import Foundation

/// Pinned reference to a real, Apache-2.0 licensed upstream Swift source file.
public struct SwiftUpstreamSourceSpec: Hashable, Codable, Sendable {
    public let symbolName: String
    public let moduleName: String
    public let repository: String
    public let tag: String
    public let relativePath: String
    public let license: String

    public init(
        symbolName: String,
        moduleName: String,
        repository: String,
        tag: String,
        relativePath: String,
        license: String = "Apache-2.0"
    ) {
        self.symbolName = symbolName
        self.moduleName = moduleName
        self.repository = repository
        self.tag = tag
        self.relativePath = relativePath
        self.license = license
    }

    public var rawURL: URL? {
        URL(string: "https://raw.githubusercontent.com/\(repository)/\(tag)/\(relativePath)")
    }
}

/// Official Apple Developer Documentation link generated dynamically without maintaining static cards.
public struct DocumentationLink: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public let title: String
    public let moduleName: String?
    public let url: URL

    public init(title: String, moduleName: String? = nil, url: URL) {
        self.id = url.absoluteString
        self.title = title
        self.moduleName = moduleName
        self.url = url
    }
}

/// Honest fallback when a symbol is not defined inside the open workspace.
public struct ExternalSymbolFallback: Identifiable, Hashable, Sendable {
    public let id: String
    public let symbolName: String
    public let reason: String
    public let upstreamSource: SwiftUpstreamSourceSpec?
    public let documentationLinks: [DocumentationLink]

    public init(
        symbolName: String,
        reason: String,
        upstreamSource: SwiftUpstreamSourceSpec? = nil,
        documentationLinks: [DocumentationLink] = []
    ) {
        self.id = "\(symbolName):\(reason)"
        self.symbolName = symbolName
        self.reason = reason
        self.upstreamSource = upstreamSource
        self.documentationLinks = documentationLinks
    }
}

/// Maps common Swift Standard Library, Concurrency, and swift-foundation types to pinned
/// Apache-2.0 upstream source files, and generates Apple Developer Documentation links for
/// proprietary SDK frameworks without bundling Apple SDK contents.
public enum SwiftExternalSources {
    public static let defaultTag = "swift-6.2-RELEASE"

    /// Known Apple SDK frameworks whose headers/interfaces are proprietary and cannot be bundled.
    public static let appleFrameworks: Set<String> = [
        "SwiftUI", "UIKit", "AppKit", "Foundation", "SwiftData", "CoreData",
        "Observation", "Combine", "UniformTypeIdentifiers", "WebKit",
        "FoundationModels", "Metal", "MetalKit", "CoreGraphics", "CoreImage",
        "CoreAnimation", "QuartzCore", "AVFoundation", "MapKit", "CloudKit",
        "UserNotifications", "StoreKit", "Security", "CryptoKit", "WidgetKit",
        "Charts", "TipKit", "PhotosUI", "Contacts", "EventKit", "HealthKit",
    ]

    /// Maps symbol name -> (moduleName, repository, relativePath).
    /// Every path is verified against `swift-6.2-RELEASE` under Apache-2.0.
    private static let stdlibEntries: [String: (module: String, repo: String, path: String)] = [
        // Swift Standard Library (swiftlang/swift)
        "String": ("Swift", "swiftlang/swift", "stdlib/public/core/String.swift"),
        "Int": ("Swift", "swiftlang/swift", "stdlib/public/core/Integers.swift"),
        "UInt": ("Swift", "swiftlang/swift", "stdlib/public/core/Integers.swift"),
        "BinaryInteger": ("Swift", "swiftlang/swift", "stdlib/public/core/Integers.swift"),
        "FixedWidthInteger": ("Swift", "swiftlang/swift", "stdlib/public/core/Integers.swift"),
        "SignedInteger": ("Swift", "swiftlang/swift", "stdlib/public/core/Integers.swift"),
        "UnsignedInteger": ("Swift", "swiftlang/swift", "stdlib/public/core/Integers.swift"),
        "Bool": ("Swift", "swiftlang/swift", "stdlib/public/core/Bool.swift"),
        "Array": ("Swift", "swiftlang/swift", "stdlib/public/core/Array.swift"),
        "Dictionary": ("Swift", "swiftlang/swift", "stdlib/public/core/Dictionary.swift"),
        "Set": ("Swift", "swiftlang/swift", "stdlib/public/core/Set.swift"),
        "Optional": ("Swift", "swiftlang/swift", "stdlib/public/core/Optional.swift"),
        "Character": ("Swift", "swiftlang/swift", "stdlib/public/core/Character.swift"),
        "Result": ("Swift", "swiftlang/swift", "stdlib/public/core/Result.swift"),
        "Range": ("Swift", "swiftlang/swift", "stdlib/public/core/Range.swift"),
        "ClosedRange": ("Swift", "swiftlang/swift", "stdlib/public/core/Range.swift"),
        "Error": ("Swift", "swiftlang/swift", "stdlib/public/core/ErrorType.swift"),
        "Codable": ("Swift", "swiftlang/swift", "stdlib/public/core/Codable.swift"),
        "Encodable": ("Swift", "swiftlang/swift", "stdlib/public/core/Codable.swift"),
        "Decodable": ("Swift", "swiftlang/swift", "stdlib/public/core/Codable.swift"),
        "Equatable": ("Swift", "swiftlang/swift", "stdlib/public/core/Equatable.swift"),
        "Hashable": ("Swift", "swiftlang/swift", "stdlib/public/core/Hashable.swift"),
        "Comparable": ("Swift", "swiftlang/swift", "stdlib/public/core/Comparable.swift"),
        "Identifiable": ("Swift", "swiftlang/swift", "stdlib/public/core/Identifiable.swift"),
        "Sendable": ("Swift", "swiftlang/swift", "stdlib/public/core/Sendable.swift"),
        "Sequence": ("Swift", "swiftlang/swift", "stdlib/public/core/Sequence.swift"),
        "Collection": ("Swift", "swiftlang/swift", "stdlib/public/core/Collection.swift"),
        // Swift Concurrency (swiftlang/swift)
        "Task": ("_Concurrency", "swiftlang/swift", "stdlib/public/Concurrency/Task.swift"),
        "TaskPriority": ("_Concurrency", "swiftlang/swift", "stdlib/public/Concurrency/Task.swift"),
        // Swift Foundation (swiftlang/swift-foundation)
        "UUID": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/UUID.swift"),
        "URL": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/URL/URL.swift"),
        "Data": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/Data/Data.swift"),
        "Date": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/Date.swift"),
        "Locale": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/Locale/Locale.swift"),
        "Calendar": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/Calendar/Calendar.swift"),
        "Decimal": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/Decimal/Decimal.swift"),
        "JSONDecoder": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/JSON/JSONDecoder.swift"),
        "JSONEncoder": ("Foundation", "swiftlang/swift-foundation", "Sources/FoundationEssentials/JSON/JSONEncoder.swift"),
    ]

    public static func upstreamSource(for symbolName: String) -> SwiftUpstreamSourceSpec? {
        guard let entry = stdlibEntries[symbolName] else { return nil }
        return SwiftUpstreamSourceSpec(
            symbolName: symbolName,
            moduleName: entry.module,
            repository: entry.repo,
            tag: defaultTag,
            relativePath: entry.path,
            license: "Apache-2.0"
        )
    }

    public static func documentationLinks(
        for symbolName: String,
        importedModules: [String]
    ) -> [DocumentationLink] {
        var links: [DocumentationLink] = []
        let slug = symbolName.lowercased()

        // If the symbol is a known Swift stdlib symbol, always offer Swift docs first.
        if let spec = upstreamSource(for: symbolName) {
            let modSlug = spec.moduleName == "_Concurrency" ? "swift" : spec.moduleName.lowercased()
            if let url = URL(string: "https://developer.apple.com/documentation/\(modSlug)/\(slug)") {
                links.append(DocumentationLink(
                    title: "\(spec.moduleName).\(symbolName) — Apple Docs",
                    moduleName: spec.moduleName,
                    url: url
                ))
            }
        }

        // Offer direct Apple Developer Documentation links for Apple frameworks imported by the file.
        let matchingApple = importedModules
            .filter { appleFrameworks.contains($0) }
            .sorted()
        for module in matchingApple {
            let modSlug = module.lowercased()
            if let url = URL(string: "https://developer.apple.com/documentation/\(modSlug)/\(slug)"),
               !links.contains(where: { $0.url == url }) {
                links.append(DocumentationLink(
                    title: "\(module).\(symbolName) — Apple Docs",
                    moduleName: module,
                    url: url
                ))
            }
        }

        // Always include a live Apple Developer Documentation search fallback.
        if let encoded = symbolName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let searchURL = URL(string: "https://developer.apple.com/search/?q=\(encoded)") {
            links.append(DocumentationLink(
                title: "Search Apple Docs for \"\(symbolName)\"",
                moduleName: nil,
                url: searchURL
            ))
        }

        return links
    }

    public static func fallback(
        for symbolName: String,
        importedModules: [String],
        fetchFailureReason: String? = nil
    ) -> ExternalSymbolFallback {
        let upstream = upstreamSource(for: symbolName)
        let links = documentationLinks(for: symbolName, importedModules: importedModules)
        let appleImports = importedModules.filter { appleFrameworks.contains($0) }.sorted()

        let reason: String
        if let fetchFailureReason, upstream != nil {
            reason = "Open-source \(upstream!.moduleName) source for '\(symbolName)' could not be downloaded (\(fetchFailureReason)). Open Apple's official documentation online instead."
        } else if !appleImports.isEmpty {
            let list = appleImports.joined(separator: ", ")
            reason = "'\(symbolName)' is not defined in this workspace. It may come from Apple's proprietary SDK (\(list)), whose headers and interfaces cannot be bundled. Use the official Apple Documentation links below."
        } else {
            reason = "No declaration for '\(symbolName)' was found in the indexed workspace."
        }

        return ExternalSymbolFallback(
            symbolName: symbolName,
            reason: reason,
            upstreamSource: upstream,
            documentationLinks: links
        )
    }

    /// Finds the best UTF-16 character offset for `symbolName`'s declaration inside an upstream Swift file.
    public static func declarationOffset(of symbolName: String, in source: String) -> Int {
        let escaped = NSRegularExpression.escapedPattern(for: symbolName)
        let patterns = [
            #"(?m)^(?:public\s+|frozen\s+|@frozen\s+|@available[^\n]*\s+|final\s+)*(?:struct|class|enum|protocol|actor)\s+\#(escaped)\b"#,
            #"(?m)^(?:public\s+)*typealias\s+\#(escaped)\b"#,
            #"\b(?:struct|class|enum|protocol|actor|typealias)\s+\#(escaped)\b"#,
        ]
        let ns = source as NSString
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: source, range: NSRange(location: 0, length: ns.length)) {
                return match.range.location
            }
        }
        return 0
    }
}
