import Foundation

public struct SourceResponse: Sendable {
    public let status: Int
    public let data: Data

    public init(status: Int, data: Data) {
        self.status = status
        self.data = data
    }

    var isSuccess: Bool { (200..<300).contains(status) }
}

/// Fetches library source over the network. Implementations accept only HTTPS and refuse a response larger
/// than `maxBytes`. Tests supply fixtures.
public protocol SourceTransport: Sendable {
    func get(_ url: URL, maxBytes: Int) async throws -> SourceResponse
}

/// Fetches over `URLSession`. A response goes to a temporary file first and is mapped from there, so a large
/// archive does not have to fit in memory.
public struct HTTPSSourceTransport: SourceTransport {
    private static let timeout: TimeInterval = 30

    public init() {}

    public func get(_ url: URL, maxBytes: Int) async throws -> SourceResponse {
        guard url.scheme == "https" else { throw URLError(.appTransportSecurityRequiresSecureConnection) }
        var request = URLRequest(url: url, timeoutInterval: Self.timeout)
        request.setValue("BSDisplayCode", forHTTPHeaderField: "User-Agent")
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let response = response as? HTTPURLResponse, response.url?.scheme == "https" else {
            throw URLError(.badServerResponse)
        }
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? .max
        guard size <= maxBytes else { throw URLError(.dataLengthExceedsMaximum) }
        return SourceResponse(status: response.statusCode, data: try Data(contentsOf: file, options: .mappedIfSafe))
    }
}
