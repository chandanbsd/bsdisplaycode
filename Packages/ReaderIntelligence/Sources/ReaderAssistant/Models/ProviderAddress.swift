import Foundation

/// The address of a provider, checked before anything is sent to it: HTTPS anywhere, and plain HTTP only to a server
/// on the local network.
public enum ProviderAddress {
    public enum Problem: LocalizedError, Hashable {
        case unreadable
        case unencrypted

        public var errorDescription: String? {
            switch self {
            case .unreadable: "Enter the address of a server, such as https://api.example.com/v1."
            case .unencrypted: "Only a server on your local network can be used without HTTPS."
            }
        }
    }

    /// Reads an address as people type it. Without a scheme, a local server gets HTTP and any other gets HTTPS.
    public static func url(from text: String, format: ModelProvider.Format) throws -> URL {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") {
            let host = URL(string: "http://\(text)")?.host() ?? ""
            text = (isLocal(host) ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text), let host = parts.host, !host.isEmpty, parts.user == nil,
              parts.password == nil, parts.query == nil, parts.fragment == nil else { throw Problem.unreadable }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = host.lowercased()
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        // Both formats have their endpoints under `/v1`, which most people leave out.
        if parts.path.isEmpty { parts.path = "/v1" }
        guard let url = parts.url else { throw Problem.unreadable }
        try check(url)
        return url
    }

    public static func check(_ url: URL) throws {
        guard let host = url.host(), !host.isEmpty else { throw Problem.unreadable }
        switch url.scheme?.lowercased() {
        case "https": return
        case "http": if !isLocal(host) { throw Problem.unencrypted }
        default: throw Problem.unreadable
        }
    }

    /// Whether a host can only be on this device or its own network.
    public static func isLocal(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".local") || host.hasSuffix(".localhost") { return true }
        if host.contains(":") {
            let address = host.split(separator: "%").first.map(String.init) ?? host
            var bytes = in6_addr()
            guard inet_pton(AF_INET6, address, &bytes) == 1 else { return false }
            let octets = withUnsafeBytes(of: &bytes) { Array($0) }
            let isLoopback = octets.dropLast().allSatisfy { $0 == 0 } && octets.last == 1
            return isLoopback || octets[0] & 0xFE == 0xFC || (octets[0] == 0xFE && octets[1] & 0xC0 == 0x80)
        }
        // Only the usual spelling counts: `127.1` or `0x7f000001` would be read differently by different code.
        let fields = host.split(separator: ".", omittingEmptySubsequences: false)
        let octets = fields.compactMap { field in UInt8(field).flatMap { String($0) == field ? $0 : nil } }
        guard fields.count == 4, octets.count == 4 else { return false }
        return switch (octets[0], octets[1]) {
        case (127, _), (10, _), (192, 168), (169, 254): true
        case (172, 16...31): true
        default: false
        }
    }
}
