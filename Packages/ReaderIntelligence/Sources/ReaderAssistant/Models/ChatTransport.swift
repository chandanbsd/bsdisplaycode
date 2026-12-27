import Foundation

/// A server's answer, whose lines arrive as they are sent.
public struct ChatResponse: Sendable {
    public let status: Int
    public let lines: AsyncThrowingStream<String, any Error>

    public init(status: Int, lines: AsyncThrowingStream<String, any Error>) {
        self.status = status
        self.lines = lines
    }

    func body(limit: Int = 4_000_000) async throws -> Data {
        var body = Data()
        for try await line in lines {
            body.append(contentsOf: line.utf8)
            body.append(10)
            guard body.count <= limit else { throw ModelError.unreadableReply }
        }
        return body
    }
}

public protocol ChatTransport: Sendable {
    func send(_ request: URLRequest) async throws -> ChatResponse
}

/// Sends over the network, keeps nothing on disk and never follows a redirect, which would hand the code and the key
/// to an address nobody agreed to.
public final class NetworkTransport: NSObject, ChatTransport, URLSessionTaskDelegate {
    private let session: URLSession

    public override init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        // A local server can take minutes to load a model before it says anything.
        configuration.timeoutIntervalForRequest = 300
        session = URLSession(configuration: configuration)
    }

    public func send(_ request: URLRequest) async throws -> ChatResponse {
        guard let url = request.url else { throw ModelError.unreadableReply }
        try ProviderAddress.check(url)
        let (bytes, response): (URLSession.AsyncBytes, URLResponse)
        do {
            (bytes, response) = try await session.bytes(for: request, delegate: self)
        } catch let error as URLError where error.code != .cancelled {
            throw ModelError.unreachable(host: url.host() ?? "The server")
        }
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ModelError.unreadableReply }
        let lines = AsyncThrowingStream<String, any Error> { continuation in
            let task = Task {
                do {
                    for try await line in bytes.lines { continuation.yield(line) }
                    continuation.finish()
                } catch let error as URLError where error.code != .cancelled {
                    continuation.finish(throwing: ModelError.interrupted)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return ChatResponse(status: status, lines: lines)
    }

    public func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? { nil }
}

extension ChatTransport {
    /// Sends a request and reads the JSON of each `data:` line. Both formats put one whole event on a line. Returns
    /// whether the server said that the stream is over.
    @discardableResult
    func events(
        for request: URLRequest, model: String, offeredLookups: Bool, _ handle: (JSONValue) throws -> Void
    ) async throws -> Bool {
        let response = try await send(request)
        guard (200..<300).contains(response.status) else {
            throw ModelError.from(
                status: response.status, body: try await response.body(), model: model, offeredLookups: offeredLookups
            )
        }
        var isStream = false
        var isOver = false
        for try await line in response.lines where line.hasPrefix("data:") {
            isStream = true
            let data = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            isOver = data == "[DONE]"
            if isOver { break }
            guard let event = try? JSONValue(parsing: data) else { throw ModelError.unreadableReply }
            if let error = event["error"], error != .null {
                let status = error["code"]?.integer ?? Self.status(ofErrorType: error["type"]?.string)
                throw ModelError.from(
                    status: status, body: Data(data.utf8), model: model, offeredLookups: offeredLookups
                )
            }
            try handle(event)
        }
        try Task.checkCancellation()
        guard isStream else { throw ModelError.unreadableReply }
        return isOver
    }

    /// An error that comes after the answer has begun has a type and no status.
    private static func status(ofErrorType type: String?) -> Int {
        switch type {
        case "rate_limit_error", "overloaded_error": 429
        case "authentication_error": 401
        case "billing_error": 402
        default: 500
        }
    }

    func json(for request: URLRequest) async throws -> JSONValue {
        let response = try await send(request)
        let body = try await response.body()
        guard (200..<300).contains(response.status) else {
            throw ModelError.from(status: response.status, body: body, model: "", offeredLookups: false)
        }
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: body) else { throw ModelError.unreadableReply }
        return value
    }
}
