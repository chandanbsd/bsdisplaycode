import Foundation

/// Links to Oracle's documentation for JDK types, whose source is not available to the reader.
enum JavaDocumentation {
    private static let implicitTypes: Set<String> = [
        "Boolean", "Class", "Double", "Exception", "Integer", "Math", "Object", "String", "System", "Thread", "Throwable",
    ]
    private static let baseModulePackages = [
        "java.lang.", "java.util.", "java.io.", "java.time.", "java.math.", "java.nio.", "java.net.",
    ]
    /// The first release whose documentation is organised by module.
    private static let oldestVersion = 11

    /// Documentation for a name that the file's imports, or `java.lang`, place in the JDK. Returns `nil` for any
    /// other name. Without one agreed Java version the fallback explains that and links to nothing.
    static func fallback(for name: String, imports: [String], projects: [JavaProject]) -> ExternalSymbolFallback? {
        let imported = imports.first { $0.hasPrefix("java.") && $0.hasSuffix(".\(name)") }
        guard let type = imported ?? (implicitTypes.contains(name) ? "java.lang.\(name)" : nil),
              let module = module(of: type) else { return nil }
        let versions = projects.reduce(into: Set<Int>()) { $0.formUnion($1.javaVersions) }
        guard versions.count == 1, let version = versions.first, version >= oldestVersion else {
            return ExternalSymbolFallback(
                symbolName: name, reason: "The JDK version is unverified. No matching local declaration was found."
            )
        }
        let path = type.replacingOccurrences(of: ".", with: "/")
        guard let url = URL(string: "https://docs.oracle.com/en/java/javase/\(version)/docs/api/\(module)/\(path).html")
        else { return nil }
        return ExternalSymbolFallback(
            symbolName: name,
            reason: "Local JDK source unavailable. Documentation uses the declared Java \(version) target. "
                + "The installed toolchain is unverified.",
            links: [DocumentationLink(title: type, url: url)]
        )
    }

    private static func module(of type: String) -> String? {
        if type.hasPrefix("java.sql.") { return "java.sql" }
        if type.hasPrefix("java.net.http.") { return "java.net.http" }
        return baseModulePackages.contains(where: type.hasPrefix) ? "java.base" : nil
    }
}
