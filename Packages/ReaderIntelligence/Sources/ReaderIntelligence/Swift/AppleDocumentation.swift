import Foundation

/// Links to Apple's documentation for symbols of its proprietary frameworks, whose headers and interfaces
/// cannot be bundled.
enum AppleDocumentation {
    private static let frameworks: Set<String> = [
        "AVFoundation", "AppKit", "Charts", "CloudKit", "Combine", "Contacts", "CoreAnimation", "CoreData",
        "CoreGraphics", "CoreImage", "CryptoKit", "EventKit", "Foundation", "FoundationModels", "HealthKit",
        "MapKit", "Metal", "MetalKit", "Observation", "PhotosUI", "QuartzCore", "Security", "StoreKit",
        "SwiftData", "SwiftUI", "TipKit", "UIKit", "UniformTypeIdentifiers", "UserNotifications", "WebKit",
        "WidgetKit",
    ]

    static func covers(_ imports: [String]) -> Bool {
        imports.contains(where: frameworks.contains)
    }

    /// - Parameter downloadFailure: Why open source that exists for the symbol could not be fetched.
    static func fallback(
        for symbolName: String, imports: [String], downloadFailure: String? = nil
    ) -> ExternalSymbolFallback {
        let imported = imports.filter(frameworks.contains).sorted()
        let source = SwiftSourceCatalog.file(declaring: symbolName)
        let reason = if let downloadFailure {
            "Open-source \(source?.moduleName ?? "Swift") source for '\(symbolName)' could not be downloaded "
                + "(\(downloadFailure)). Open Apple's official documentation online instead."
        } else {
            "'\(symbolName)' is not defined in this workspace. It may come from Apple's proprietary SDK "
                + "(\(imported.joined(separator: ", "))), whose headers and interfaces cannot be bundled. "
                + "Use the official Apple Documentation links below."
        }
        return ExternalSymbolFallback(
            symbolName: symbolName, reason: reason,
            links: links(for: symbolName, declaredIn: source?.moduleName, imports: imported)
        )
    }

    /// The declaring module first, then each imported framework that might declare the symbol, then a search.
    private static func links(for symbolName: String, declaredIn module: String?, imports: [String]) -> [DocumentationLink] {
        var modules = imports
        if let module {
            modules.removeAll { $0 == module }
            modules.insert(module, at: 0)
        }
        let site = URL(string: "https://developer.apple.com")!
        let pages = modules.map { module in
            let slug = module == "_Concurrency" ? "swift" : module.lowercased()
            return DocumentationLink(
                title: "\(module).\(symbolName) — Apple Docs",
                url: site.appending(path: "documentation/\(slug)/\(symbolName.lowercased())")
            )
        }
        return pages + [DocumentationLink(
            title: "Search Apple Docs for \"\(symbolName)\"",
            url: site.appending(path: "search/").appending(queryItems: [URLQueryItem(name: "q", value: symbolName)])
        )]
    }
}
