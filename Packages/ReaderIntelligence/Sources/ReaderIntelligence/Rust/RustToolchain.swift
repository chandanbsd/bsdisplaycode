import Foundation

/// Which release of Rust a project uses, from what it states. A moving channel names no release.
enum RustToolchain {
    struct Release: Hashable, Sendable {
        /// `1.75.0`, `1.75` or `nightly-2024-01-01`.
        let name: String
        /// Where Rust publishes the list of the release's files with their checksums.
        let manifest: String
    }

    enum Selection: Hashable, Sendable {
        case release(Release, note: String?)
        case unavailable(reason: String)
    }

    static let unstated = "The project states no Rust version, so no standard library source was chosen. "
        + "Add a rust-toolchain.toml, or `rust-version` in Cargo.toml."

    private static let version = TextPattern(#"^(\d+\.\d+(?:\.\d+)?)(?:-[a-z0-9_]+(?:-[a-z0-9_]+)+)?$"#)
    private static let dated = TextPattern(#"^((?:nightly|beta)-\d{4}-\d{2}-\d{2})(?:-.+)?$"#)

    /// - Parameters:
    ///   - channel: What a `rust-toolchain` file asks for.
    ///   - oldest: The `rust-version` of the package, which is the oldest one it supports.
    static func select(channel: String?, oldest: String?) -> Selection {
        if let channel {
            if let release = release(channel) { return .release(release, note: nil) }
            return .unavailable(
                reason: "The project uses Rust's '\(channel)' channel, which names no fixed release, so no standard library source was chosen."
            )
        }
        guard let oldest else { return .unavailable(reason: unstated) }
        guard let release = release(oldest) else {
            return .unavailable(reason: "The project's Rust version \"\(oldest)\" does not name a release.")
        }
        return .release(
            release, note: "The project supports Rust \(oldest) and later, so this is the oldest version it allows."
        )
    }

    private static func release(_ name: String) -> Release? {
        let root = "https://static.rust-lang.org/dist"
        if let version = version.firstCapture(in: name) {
            return Release(name: version, manifest: "\(root)/channel-rust-\(version).toml")
        }
        guard let name = dated.firstCapture(in: name) else { return nil }
        let parts = name.split(separator: "-", maxSplits: 1)
        return Release(name: name, manifest: "\(root)/\(parts[1])/channel-rust-\(parts[0]).toml")
    }

    struct Source: Hashable {
        let version: String
        let url: String
        let sha256: String
    }

    /// The standard library's archive in a release manifest. The manifest lists every tool for every platform, so
    /// only the two tables about the source are parsed.
    static func source(in manifest: String) -> Source? {
        func table(_ header: String) -> [String: TOMLValue]? {
            guard let start = manifest.range(of: "\n\(header)\n") else { return nil }
            let rest = manifest[start.upperBound...]
            return TOMLDocument.parse(String(rest[..<(rest.range(of: "\n[")?.lowerBound ?? rest.endIndex)]))
        }
        guard let version = table("[pkg.rust-src]")?["version"]?.stringValue,
              let files = table("[pkg.rust-src.target.\"*\"]"), let url = files["url"]?.stringValue,
              let hash = files["hash"]?.stringValue, url.hasPrefix("https://static.rust-lang.org/") else { return nil }
        return Source(version: String(version.prefix { $0 != " " }), url: url, sha256: hash)
    }
}
