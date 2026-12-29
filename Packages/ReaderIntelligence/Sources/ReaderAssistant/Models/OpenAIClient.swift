import Foundation

/// Speaks the chat completions format, which many providers and local servers share.
public struct OpenAIClient: ChatModel {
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
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try body.data()
        }
        return request
    }

    func body(for request: ModelRequest) -> JSONValue {
        var body: [String: JSONValue] = [
            "model": .string(model), "stream": true, "stream_options": ["include_usage": true],
            "messages": .array([["role": "system", "content": .string(request.system)]] + request.messages.joined.flatMap(encode)),
        ]
        if !request.tools.isEmpty {
            body["tools"] = .array(request.tools.map { tool in
                ["type": "function", "function": [
                    "name": .string(tool.name), "description": .string(tool.description), "parameters": tool.parameters,
                ]]
            })
            if !request.allowsLookups { body["tool_choice"] = "none" }
        }
        return .object(body)
    }

    private func encode(_ message: ModelMessage) -> [JSONValue] {
        guard message.role == .assistant else {
            let results = message.parts.compactMap { part -> JSONValue? in
                guard case .lookupResult(let result) = part else { return nil }
                return ["role": "tool", "tool_call_id": .string(result.callID), "content": .string(result.text)]
            }
            return results + (message.text.isEmpty ? [] : [["role": "user", "content": .string(message.text)]])
        }
        var fields: [String: JSONValue] = ["role": "assistant", "content": .string(message.text)]
        let calls = message.lookups
        if !calls.isEmpty {
            fields["tool_calls"] = .array(calls.map { call in
                var fields: [String: JSONValue] = [
                    "id": .string(call.id), "type": "function",
                    "function": ["name": .string(call.name), "arguments": .string(call.arguments)],
                ]
                if case .object(let extra)? = call.extra { fields.merge(extra) { own, _ in own } }
                return .object(fields)
            })
            // Some models refuse to go on after a lookup without the reasoning that led to it.
            for case .opaque(.object(let reasoning), author) in message.parts { fields.merge(reasoning) { own, _ in own } }
        }
        return [.object(fields)]
    }

    // MARK: - Replies

    private struct PartialCall {
        var id = ""
        var name = ""
        var arguments = ""
        var extra: [String: JSONValue] = [:]
    }

    public func reply(to request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        ModelEvent.stream { send in
            var text = ""
            var calls: [PartialCall] = []
            var reasoning: [String: JSONValue] = [:]
            var usage: TokenUsage?
            var ending: String?
            let urlRequest = try Self.request("chat/completions", at: provider.address, key: key, body: body(for: request))
            let isOver = try await transport.events(for: urlRequest, model: model, offeredLookups: !request.tools.isEmpty) { event in
                if let tokens = event["usage"], let input = tokens["prompt_tokens"]?.integer {
                    usage = TokenUsage(input: input, output: tokens["completion_tokens"]?.integer ?? 0)
                }
                guard let choice = event["choices"]?.array?.first else { return }
                if let reason = choice["finish_reason"]?.string { ending = reason }
                guard let delta = choice["delta"] else { return }
                if Self.keepReasoning(of: delta, in: &reasoning) { send(.thinking) }
                for call in delta["tool_calls"]?.array ?? [] { Self.add(call, to: &calls) }
                if let more = delta["content"]?.string, !more.isEmpty {
                    text += more
                    send(.text(more))
                }
            }
            guard ending != nil || !text.isEmpty || !calls.isEmpty else { throw ModelError.unreadableReply }
            // Some servers leave out one of the two ways to end. Without either, the connection broke.
            guard ending != nil || isOver else { throw ModelError.interrupted }

            var parts: [ModelMessage.Part] = reasoning.isEmpty ? [] : [.opaque(.object(reasoning), author: author)]
            if !text.isEmpty { parts.append(.text(text)) }
            // A call that was cut off can look whole, so none of a cut-off reply is run.
            let ended = Self.ending(ending)
            if ended == .complete {
                parts += calls.enumerated().map { index, call in
                    var lookup = LookupCall(
                        id: call.id.isEmpty ? "call_\(index)" : call.id, name: call.name, arguments: call.arguments
                    )
                    lookup.extra = call.extra.isEmpty ? nil : .object(call.extra)
                    return .lookup(lookup)
                }
            }
            return ModelReply(message: ModelMessage(role: .assistant, parts: parts), usage: usage, ending: ended)
        }
    }

    private static func ending(_ reason: String?) -> ModelReply.Ending {
        switch reason {
        case "length": .cutOff
        case "content_filter": .declined
        default: .complete
        }
    }

    /// Collects the reasoning that some providers want back, and says whether the model is reasoning at all.
    private static func keepReasoning(of delta: JSONValue, in reasoning: inout [String: JSONValue]) -> Bool {
        var isReasoning = delta["reasoning"]?.string?.isEmpty == false
        if let more = delta["reasoning_content"]?.string, !more.isEmpty {
            reasoning["reasoning_content"] = .string((reasoning["reasoning_content"]?.string ?? "") + more)
            isReasoning = true
        }
        if let more = delta["reasoning_details"]?.array, !more.isEmpty {
            reasoning["reasoning_details"] = .array((reasoning["reasoning_details"]?.array ?? []) + more)
            isReasoning = true
        }
        return isReasoning
    }

    /// Adds a piece of a call. Pieces of one call share an index, which some servers leave out when they send whole
    /// calls.
    private static func add(_ piece: JSONValue, to calls: inout [PartialCall]) {
        let index = piece["index"]?.integer ?? calls.count
        guard (0...calls.count).contains(index), index < 32 else { return }
        if index == calls.count { calls.append(PartialCall()) }
        if let id = piece["id"]?.string, !id.isEmpty { calls[index].id = id }
        if let name = piece["function"]?["name"]?.string, !name.isEmpty { calls[index].name = name }
        calls[index].arguments += piece["function"]?["arguments"]?.string ?? ""
        if case .object(let fields) = piece {
            for (key, value) in fields where !["index", "id", "type", "function"].contains(key) { calls[index].extra[key] = value }
        }
    }

    // MARK: - Models

    static func models(at address: URL, key: String?, transport: any ChatTransport) async throws -> [ModelInfo] {
        let list = try await transport.json(for: request("models", at: address, key: key))
        guard let entries = list["data"]?.array ?? list.array else { throw ModelError.unreadableReply }
        return entries.compactMap { entry in
            guard let id = entry["id"]?.string else { return nil }
            let context = entry["context_length"] ?? entry["context_window"] ?? entry["max_model_len"]
            return ModelInfo(id: id, contextTokens: context?.integer)
        }
    }
}

extension ModelEvent {
    /// Runs the work of one reply. It stops when nobody listens any more.
    static func stream(
        _ work: @escaping @Sendable (_ send: (ModelEvent) -> Void) async throws -> ModelReply
    ) -> AsyncThrowingStream<ModelEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let reply = try await work { _ = continuation.yield($0) }
                    continuation.yield(.reply(reply))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

extension [ModelMessage] {
    /// Messages in turns. A question that never got an answer leaves two in a row by the same side, which some models
    /// do not accept.
    var joined: [ModelMessage] {
        reduce(into: []) { result, message in
            if let last = result.last, last.role == message.role {
                let needsBreak = !last.text.isEmpty && !message.text.isEmpty
                result[result.count - 1].parts += (needsBreak ? [.text("\n\n")] : []) + message.parts
            } else {
                result.append(message)
            }
        }
    }
}
