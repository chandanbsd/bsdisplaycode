import Foundation

/// One message of a conversation, in a form that every provider's format can be made from.
public struct ModelMessage: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    public enum Part: Codable, Hashable, Sendable {
        case text(String)
        case lookup(LookupCall)
        case lookupResult(LookupResult)
        /// Something only the model that wrote it understands, such as its signed reasoning. It goes back to that
        /// model unchanged and is never shown.
        case opaque(JSONValue, author: String)
    }

    public var role: Role
    public var parts: [Part]

    public init(role: Role, parts: [Part]) {
        self.role = role
        self.parts = parts
    }

    public static func user(_ text: String) -> ModelMessage { ModelMessage(role: .user, parts: [.text(text)]) }

    public var text: String {
        parts.compactMap { if case .text(let text) = $0 { text } else { nil } }.joined()
    }

    var lookups: [LookupCall] {
        parts.compactMap { if case .lookup(let call) = $0 { call } else { nil } }
    }

    var isLookupResult: Bool {
        parts.contains { if case .lookupResult = $0 { true } else { false } }
    }
}

/// A model asking to see more code.
public struct LookupCall: Codable, Hashable, Sendable {
    public let id: String
    public let name: String
    /// The arguments as the model wrote them, which may not be valid JSON.
    public let arguments: String
    /// Fields a provider added to the call and wants back.
    var extra: JSONValue?

    public init(id: String, name: String, arguments: String) {
        self.id = id
        self.name = name
        self.arguments = arguments
    }
}

public struct LookupResult: Codable, Hashable, Sendable {
    public let callID: String
    public let text: String
    public let isError: Bool

    public init(callID: String, text: String, isError: Bool = false) {
        self.callID = callID
        self.text = text
        self.isError = isError
    }
}

/// Something a model may look up, described the way models expect it.
public struct LookupTool: Hashable, Sendable {
    let name: String
    let description: String
    let parameters: JSONValue
}

public struct TokenUsage: Codable, Hashable, Sendable {
    public var input: Int
    public var output: Int

    public init(input: Int, output: Int) {
        self.input = input
        self.output = output
    }

    static func + (left: TokenUsage, right: TokenUsage) -> TokenUsage {
        TokenUsage(input: left.input + right.input, output: left.output + right.output)
    }
}

public struct ModelRequest: Sendable {
    public var system: String
    public var messages: [ModelMessage]
    public var tools: [LookupTool] = []
    /// The tools stay in the request when no more lookups are allowed, because the messages refer to them.
    public var allowsLookups = true

    public init(system: String, messages: [ModelMessage]) {
        self.system = system
        self.messages = messages
    }
}

public struct ModelReply: Hashable, Sendable {
    public enum Ending: Hashable, Sendable {
        case complete
        /// The model stopped at a limit on its length, so the answer is cut off.
        case cutOff
        /// The provider declined to answer.
        case declined
    }

    public var message: ModelMessage
    public var usage: TokenUsage?
    public var ending: Ending

    public init(message: ModelMessage, usage: TokenUsage? = nil, ending: Ending = .complete) {
        self.message = message
        self.usage = usage
        self.ending = ending
    }
}

public enum ModelEvent: Hashable, Sendable {
    /// The model is reasoning, and there is nothing to show yet.
    case thinking
    case text(String)
    case reply(ModelReply)
}

/// A language model that can be asked. The last event is always the whole reply, unless the stream throws.
public protocol ChatModel: Sendable {
    /// How much the model can take in, with its answer, when that is known.
    var contextTokens: Int? { get }
    var supportsLookups: Bool { get }

    func reply(to request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error>
}
