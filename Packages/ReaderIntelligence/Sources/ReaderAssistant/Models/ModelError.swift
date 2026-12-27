import Foundation

/// Why a model could not answer, in words for the person who asked.
public enum ModelError: LocalizedError, Hashable, Sendable {
    case unreachable(host: String)
    case keyRefused
    case modelMissing(String)
    case tooManyRequests
    case tooLong
    case noCredit
    case lookupsUnsupported
    case redirected
    case unreadableReply
    /// The answer had begun, and its end never came.
    case interrupted
    case refused(status: Int, message: String?)
    /// Apple's model gave up, with what the system said about it.
    case onDevice(String)

    public var errorDescription: String? {
        switch self {
        case .unreachable(let host): "\(host) could not be reached. Check that it is running and that the iPad is connected."
        case .keyRefused: "The provider did not accept the API key. Check it in Settings."
        case .modelMissing(let model): "The provider has no model named \(model), or your key cannot use it."
        case .tooManyRequests: "The provider is receiving too many requests, or a limit on your account was reached. Try again later."
        case .tooLong: "This conversation is too long for the model. Start a new one, or choose a model with a larger context."
        case .noCredit: "The provider reports a billing problem with your account."
        case .lookupsUnsupported: "This model cannot look up code."
        case .redirected: "The server sent the request on to another address, so nothing more was sent. Check the address in Settings."
        case .unreadableReply: "The server's answer could not be read. It may not support this API format."
        case .interrupted: "The connection was lost before the answer was finished. Ask again."
        case .refused(let status, let message): message.map { "The provider reported: \($0)" } ?? "The provider reported error \(status)."
        case .onDevice(let detail): "Apple's model could not answer. It may be busy or still downloading, so try again later. (\(detail))"
        }
    }

    /// Reads the error body of either API format.
    static func from(status: Int, body: Data, model: String, offeredLookups: Bool) -> ModelError {
        let json = try? JSONDecoder().decode(JSONValue.self, from: body)
        let error = json?["error"] ?? json?.array?.first?["error"]
        let message = (error?["message"]?.string ?? error?.string ?? json?["message"]?.string).map { String($0.prefix(400)) }
        let text = message?.lowercased() ?? ""
        if offeredLookups, [400, 404, 422, 500].contains(status), text.contains("tool"), text.contains("support") {
            return .lookupsUnsupported
        }
        switch status {
        case 300..<400: return .redirected
        // The message of a refused key can repeat part of the key.
        case 401: return .keyRefused
        case 402: return .noCredit
        case 404 where text.contains("model") || message == nil: return .modelMissing(model)
        case 413: return .tooLong
        case 429: return .tooManyRequests
        case 400 where ["context length", "context window", "context_length", "prompt is too long", "maximum context"]
            .contains(where: text.contains): return .tooLong
        default: return .refused(status: status, message: message)
        }
    }
}
