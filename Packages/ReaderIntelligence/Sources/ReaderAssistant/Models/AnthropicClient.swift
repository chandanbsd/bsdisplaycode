import Foundation

/// Speaks Anthropic's Messages format.
public struct AnthropicClient: ChatModel {
    private static let version = "2026-10-21"
    private static let maxOutputTokens = 16_000

    let provider: ModelProvider
    let model: String
    let key: String?
    let transport: any ChatTransport

    public init(provider: ModelProvider, model: String, key: String?, transport: any ChatTransport) {
        self.provider = provider
        self.model = model
        self.key = key
        self.transport = transport
    }

    public var contextTokens: Int? { provider.contextTokens(of: model) }
    public var supportsLookups: Bool { true }
    private var author: String { "\(provider.id)/\(model)" }

    // MARK: - Requests

    static func request(_ path: String, at address: URL, key: String?, body: JSONValue? = nil) throws -> URLRequest {
        var request = URLRequest(url: address.appending(path: path))
        request.setValue(version, forHTTPHeaderField: "anthropic-version")
        if let key, !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try body.data()
        }
        return request
    }

    func body(for request: ModelRequest, withReasoning: Bool = true) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model), "max_tokens": .integer(Self.maxOutputTokens), "stream": true,
            "system": .string(request.system),
            // The code at the start is read again with every follow-up and lookup.
            "cache_control": ["type": "ephemeral"],
            "messages": .array(request.messages.joined.compactMap { encode($0, withReasoning: withReasoning) }),
        ]
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                ["name": .string(tool.name), "description": .string(tool.description), "input_schema": tool.parameters]
            })
            if !request.allowsLookups { body["tool_choice"] = ["type": "none"] }
        }
        return .object(body)
    }

    private func encode(_ message: ModelMessage, withReasoning: Bool) -> JSONValue? {
        let content = message.parts.compactMap { part -> JSONValue? in
            switch part {
            case .text(let text):
                return text.allSatisfy(\.isWhitespace) ? nil : ["type": "text", "text": .string(text)]
            case .lookup(let call):
                return [
                    "type": "tool_use", "id": .string(call.id), "name": .string(call.name),
                    "input": (try? JSONValue(parsing: call.arguments)) ?? [:],
                ]
            case .lookupResult(let result):
                return [
                    "type": "tool_result", "tool_use_id": .string(result.callID), "content": .string(result.text),
                    "is_error": .bool(result.isError),
                ]
            case .opaque(let block, let author):
                return withReasoning && author == self.author ? block : nil
            }
        }
        return content.isEmpty ? nil : ["role": .string(message.role.rawValue), "content": .array(content)]
    }

    // MARK: - Replies

    public func reply(to request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        ModelEvent.stream { send in
            do {
                return try await reply(to: request, withReasoning: true, send: send)
            } catch ModelError.refused(status: 400, _) where request.messages.contains(where: hasReasoning) {
                // Signed reasoning is refused once the account behind the key has changed. The conversation can go on
                // without it. Nothing was answered yet, so nothing is shown twice.
                return try await reply(to: request, withReasoning: false, send: send)
            }
        }
    }

    private func hasReasoning(_ message: ModelMessage) -> Bool {
        message.parts.contains { if case .opaque(_, author) = $0 { true } else { false } }
    }

    private struct Block {
        var start: JSONValue
        var text = ""
        var signature = ""
    }

    private func reply(
        to request: ModelRequest, withReasoning: Bool, send: (ModelEvent) -> Void
    ) async throws -> ModelReply {
        var blocks: [Int: Block] = [:]
        var usage = TokenUsage(input: 0, output: 0)
        var ending: String?
        let urlRequest = try Self.request(
            "messages", at: provider.address, key: key, body: body(for: request, withReasoning: withReasoning)
        )
        try await transport.events(for: urlRequest, model: model, offeredLookups: !request.tools.isEmpty) { event in
            let index = event["index"]?.integer ?? 0
            switch event["type"]?.string {
            case "message_start":
                let tokens = event["message"]?["usage"]
                usage.input = ["input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"]
                    .reduce(0) { $0 + (tokens?[$1]?.integer ?? 0) }
            case "content_block_start":
                guard let block = event["content_block"] else { return }
                blocks[index] = Block(start: block)
                if block["type"]?.string != "text" { send(.thinking) }
            case "content_block_delta":
                guard let delta = event["delta"] else { return }
                if let text = delta["text"]?.string {
                    blocks[index]?.text += text
                    send(.text(text))
                } else if let more = delta["partial_json"]?.string ?? delta["thinking"]?.string {
                    blocks[index]?.text += more
                } else if let signature = delta["signature"]?.string {
                    blocks[index]?.signature += signature
                }
            case "message_delta":
                ending = event["delta"]?["stop_reason"]?.string ?? ending
                usage.output = event["usage"]?["output_tokens"]?.integer ?? usage.output
            default: return
            }
        }
        // The stream broke off if the server never said why it stopped.
        guard let ending else { throw blocks.isEmpty ? ModelError.unreadableReply : .interrupted }
        let parts = blocks.sorted { $0.key < $1.key }.compactMap { part(from: $0.value, runsLookups: ending == "tool_use") }
        let ended: ModelReply.Ending = switch ending {
        case "max_tokens", "model_context_window_exceeded": .cutOff
        case "refusal": .declined
        default: .complete
        }
        return ModelReply(message: ModelMessage(role: .assistant, parts: parts), usage: usage, ending: ended)
    }

    private func part(from block: Block, runsLookups: Bool) -> ModelMessage.Part? {
        switch block.start["type"]?.string {
        case "text":
            let text = (block.start["text"]?.string ?? "") + block.text
            return text.isEmpty ? nil : .text(text)
        case "tool_use":
            guard runsLookups, let id = block.start["id"]?.string, let name = block.start["name"]?.string else { return nil }
            return .lookup(LookupCall(id: id, name: name, arguments: block.text.isEmpty ? "{}" : block.text))
        case "thinking":
            guard case .object(var fields) = block.start else { return nil }
            fields["thinking"] = .string((fields["thinking"]?.string ?? "") + block.text)
            fields["signature"] = .string((fields["signature"]?.string ?? "") + block.signature)
            return .opaque(.object(fields), author: author)
        default:
            return .opaque(block.start, author: author)
        }
    }

    // MARK: - Models

    static func models(at address: URL, key: String?, transport: any ChatTransport) async throws -> [ModelInfo] {
        var url = try request("models", at: address, key: key)
        url.url?.append(queryItems: [URLQueryItem(name: "limit", value: "1000")])
        guard let entries = try await transport.json(for: url)["data"]?.array else { throw ModelError.unreadableReply }
        return entries.compactMap { entry in
            entry["id"]?.string.map { ModelInfo(id: $0, contextTokens: entry["max_input_tokens"]?.integer) }
        }
    }
}

extension ModelProvider {
    /// The provider's client for one of its models.
    public func client(for model: String, key: String?, transport: any ChatTransport) -> any ChatModel {
        switch format {
        case .openAI: OpenAIClient(provider: self, model: model, key: key, transport: transport)
        case .anthropic: AnthropicClient(provider: self, model: model, key: key, transport: transport)
        }
    }

    /// Asks a server for its models, which also shows whether the address and the key work. No code is sent.
    public static func models(
        at address: URL, format: Format, key: String?, transport: any ChatTransport
    ) async throws -> [ModelInfo] {
        let models = switch format {
        case .openAI: try await OpenAIClient.models(at: address, key: key, transport: transport)
        case .anthropic: try await AnthropicClient.models(at: address, key: key, transport: transport)
        }
        return models.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }
}
