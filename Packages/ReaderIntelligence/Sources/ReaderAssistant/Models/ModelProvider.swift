import Foundation

/// Someone who answers questions: a company with an API, or a server of the person's own. The key is not part of it.
public struct ModelProvider: Codable, Hashable, Identifiable, Sendable {
    public enum Format: String, Codable, CaseIterable, Sendable {
        case openAI
        case anthropic
    }

    public let id: UUID
    public var name: String
    public var format: Format
    public var address: URL
    /// The models to choose from in the chat.
    public var models: [ModelInfo]
    /// How much its models take in, when the person set it because the server does not say.
    public var contextTokens: Int?
    /// The address that the person agreed to send code to. A changed address needs a new answer.
    public var approvedAddress: URL?

    public init(
        id: UUID = UUID(), name: String, format: Format, address: URL, models: [ModelInfo] = [], contextTokens: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.format = format
        self.address = address
        self.models = models
        self.contextTokens = contextTokens
    }

    public var isApproved: Bool { approvedAddress == address }
    public var isLocal: Bool { address.host().map(ProviderAddress.isLocal) ?? false }

    /// What to assume when nobody says. Servers like Ollama load a model with little room unless told otherwise, and
    /// cut the start of a longer conversation off without a word. OpenAI does not say either, and its current chat models
    /// take at least this much.
    public func contextTokens(of model: String) -> Int {
        contextTokens ?? models.first { $0.id == model }?.contextTokens ?? (isLocal ? 4096 : address.host() == "api.openai.com" ? 128_000 : 32_000)
    }
}

public struct ModelInfo: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public var contextTokens: Int?

    public init(id: String, contextTokens: Int? = nil) {
        self.id = id
        self.contextTokens = contextTokens
    }
}

/// A provider with its address filled in.
public struct ProviderPreset: Hashable, Identifiable, Sendable {
    public let name: String
    public let format: ModelProvider.Format
    public let address: String
    public let needsKey: Bool

    public var id: String { name }

    public static let all = [
        ProviderPreset(name: "OpenAI", format: .openAI, address: "https://api.openai.com/v1", needsKey: true),
        ProviderPreset(name: "Anthropic", format: .anthropic, address: "https://api.anthropic.com/v1", needsKey: true),
        ProviderPreset(name: "OpenRouter", format: .openAI, address: "https://openrouter.ai/api/v1", needsKey: true),
        ProviderPreset(name: "Ollama", format: .openAI, address: "http://localhost:11434/v1", needsKey: false),
    ]
}
