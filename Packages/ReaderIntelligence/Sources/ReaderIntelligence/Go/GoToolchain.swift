import Foundation

/// Which release of Go a project uses, from what it states.
enum GoToolchain {
    enum Selection: Hashable, Sendable {
        /// A release such as `1.22.3`, and why it was chosen when the project names no single one.
        case release(String, note: String?)
        case unavailable(reason: String)
    }

    private static let version = TextPattern(#"^(?:go)?(\d+\.\d+(?:\.\d+)?)(?:-.+)?$"#)

    /// - Parameters:
    ///   - exact: What a `.go-version` file or a `toolchain` line names.
    ///   - oldest: The `go` line, which is the oldest version the project supports.
    static func select(exact: String?, oldest: String?) -> Selection {
        if let release = exact.flatMap(version.firstCapture) { return .release(firstRelease(of: release), note: nil) }
        guard let oldest else {
            return .unavailable(
                reason: "The project states no Go version, so no standard library source was chosen. Add a `go` line to go.mod."
            )
        }
        guard let release = version.firstCapture(in: oldest) else {
            return .unavailable(reason: "The project's Go version \"\(oldest)\" does not name a release.")
        }
        return .release(
            firstRelease(of: release), note: "The project supports Go \(oldest) and later, so this is the oldest version it allows."
        )
    }

    /// Since Go 1.21 the first release of a version ends in `.0`. Before, it was named by the version alone.
    private static func firstRelease(of version: String) -> String {
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 2 && (parts[0], parts[1]) >= (1, 21) ? "\(version).0" : version
    }
}
