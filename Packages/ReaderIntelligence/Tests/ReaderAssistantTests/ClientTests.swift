import Foundation
import Testing
@testable import ReaderAssistant

private let tools = LookupKind.allCases.map(\.tool)

@Suite struct OpenAIClientTests {
    /// As Ollama 0.40 sends it, shortened.
    private let lookupStream = """
        data: {"choices":[{"index":0,"delta":{"role":"assistant","content":"","reasoning":"The"},"finish_reason":null}]}
        data: {"choices":[{"index":0,"delta":{"tool_calls":[{"id":"call_a","index":0,"type":"function","function":{"name":"find_definition","arguments":"{\\"name\\":"}}]},"finish_reason":null}]}
        data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"\\"IsTrivia\\"}"}}]},"finish_reason":null}]}
        data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}
        data: {"choices":[],"usage":{"prompt_tokens":305,"completion_tokens":225,"total_tokens":530}}
        data: [DONE]
        """

    private func client(_ transport: FakeChatTransport, key: String? = "secret") -> OpenAIClient {
        OpenAIClient(provider: .test(.openAI), model: "m", key: key, transport: transport)
    }

    @Test func readsAStreamedLookup() async throws {
        let transport = FakeChatTransport((200, lookupStream))
        var request = ModelRequest(system: "s", messages: [.user("q")])
        request.tools = tools
        let (events, reply) = try await collect(client(transport).reply(to: request))
        #expect(events.first == .thinking)
        #expect(reply.message.lookups == [LookupCall(id: "call_a", name: "find_definition", arguments: #"{"name":"IsTrivia"}"#)])
        #expect(reply.usage == TokenUsage(input: 305, output: 225))
        #expect(transport.requests[0].url?.absoluteString == "https://api.example.com/v1/chat/completions")
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer secret")
        #expect(try transport.body(0)["tools"]?.array?.count == 3)
    }

    @Test func readsTextAsItArrives() async throws {
        let transport = FakeChatTransport((200, """
            : keep-alive
            data: {"choices":[{"delta":{"content":"It "}}]}
            data: {"choices":[{"delta":{"content":"skips."},"finish_reason":"length"}]}
            """))
        let (events, reply) = try await collect(client(transport, key: nil).reply(to: ModelRequest(system: "", messages: [])))
        #expect(events.prefix(2) == [.text("It "), .text("skips.")])
        #expect(reply.message.text == "It skips.")
        #expect(reply.ending == .cutOff)
        #expect(transport.requests[0].value(forHTTPHeaderField: "Authorization") == nil)
    }

    /// Some servers send no reason for the end, and some no `[DONE]`. Without both, half an answer must not pass for a
    /// whole one.
    @Test func tellsAnAnswerThatBrokeOffFromAWholeOne() async throws {
        let half = #"data: {"choices":[{"delta":{"content":"It sk"}}]}"#
        await #expect(throws: ModelError.interrupted) {
            try await collect(client(FakeChatTransport((200, half))).reply(to: ModelRequest(system: "", messages: [])))
        }
        let ended = FakeChatTransport((200, half + "\ndata: [DONE]"))
        #expect(try await collect(client(ended).reply(to: ModelRequest(system: "", messages: []))).reply.ending == .complete)
    }

    @Test func doesNotRunALookupThatWasCutOff() async throws {
        let stream = lookupStream.replacingOccurrences(of: "\"finish_reason\":\"tool_calls\"", with: "\"finish_reason\":\"length\"")
        let (_, reply) = try await collect(client(FakeChatTransport((200, stream))).reply(to: ModelRequest(system: "", messages: [])))
        #expect(reply.message.lookups.isEmpty)
    }

    @Test func sendsBackWhatAProviderNeedsAfterALookup() async throws {
        let transport = FakeChatTransport((200, """
            data: {"choices":[{"delta":{"reasoning_content":"because"}}]}
            data: {"choices":[{"delta":{"tool_calls":[{"id":"a","extra_content":{"google":{"thought_signature":"xyz"}},"function":{"name":"read_file","arguments":"{}"}}]},"finish_reason":"tool_calls"}]}
            """))
        let client = client(transport)
        let (_, reply) = try await collect(client.reply(to: ModelRequest(system: "", messages: [.user("q")])))
        let result = ModelMessage(role: .user, parts: [.lookupResult(LookupResult(callID: "a", text: "code"))])
        let messages = try #require(client.body(for: ModelRequest(system: "s", messages: [.user("q"), reply.message, result]))["messages"]?.array)
        #expect(messages.map { $0["role"]?.string } == ["system", "user", "assistant", "tool"])
        #expect(messages[2]["reasoning_content"] == "because")
        #expect(messages[2]["tool_calls"]?.array?.first?["extra_content"]?["google"]?["thought_signature"] == "xyz")

        // Another model gets the lookup, and none of the reasoning.
        let other = OpenAIClient(provider: .test(.openAI), model: "n", key: nil, transport: transport)
        let sent = try #require(other.body(for: ModelRequest(system: "s", messages: [reply.message]))["messages"]?.array)
        #expect(sent[1]["reasoning_content"] == nil)
    }

    @Test(arguments: [
        (400, #"{"error":{"message":"registry.ollama.ai/library/gemma3:4b does not support tools"}}"#, ModelError.lookupsUnsupported),
        (404, #"{"error":{"message":"No endpoints found that support tool use."}}"#, .lookupsUnsupported),
        (401, #"{"error":{"message":"Incorrect API key provided: sk-12345"}}"#, .keyRefused),
        (404, #"{"error":{"message":"model \"m\" not found, try pulling it first"}}"#, .modelMissing("m")),
        (429, "", .tooManyRequests),
        (302, "", .redirected),
        (400, #"{"error":{"message":"This model's maximum context length is 8192 tokens."}}"#, .tooLong),
        (400, #"{"error":"bad"}"#, .refused(status: 400, message: "bad")),
        (200, "<html>Welcome</html>", .unreadableReply),
        (200, #"data: {"error":{"message":"Overloaded","type":"overloaded_error"}}"#, .tooManyRequests),
    ])
    func explainsFailures(status: Int, body: String, expected: ModelError) async throws {
        var request = ModelRequest(system: "", messages: [.user("q")])
        request.tools = tools
        await #expect(throws: expected) { try await collect(client(FakeChatTransport((status, body))).reply(to: request)) }
    }

    @Test func neverRepeatsAKeyInAnError() {
        let error = ModelError.from(
            status: 401, body: Data(#"{"error":{"message":"Incorrect API key provided: sk-12345"}}"#.utf8), model: "", offeredLookups: false
        )
        #expect(error.localizedDescription.contains("sk-") == false)
    }

    @Test func listsModels() async throws {
        let transport = FakeChatTransport((200, #"{"object":"list","data":[{"id":"b"},{"id":"a","context_length":8192}]}"#))
        let models = try await ModelProvider.models(at: ModelProvider.test(.openAI).address, format: .openAI, key: nil, transport: transport)
        #expect(models == [ModelInfo(id: "a", contextTokens: 8192), ModelInfo(id: "b")])
    }

    @Test func joinsQuestionsThatGotNoAnswer() {
        let messages = [ModelMessage.user("one"), .user("two")].joined
        #expect(messages.map(\.text) == ["one\n\ntwo"])
    }
}

@Suite struct AnthropicClientTests {
    private let lookupStream = """
        event: message_start
        data: {"type":"message_start","message":{"id":"msg","usage":{"input_tokens":10,"cache_read_input_tokens":90,"output_tokens":1}}}
        data: {"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}
        data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}
        data: {"type":"content_block_stop","index":0}
        data: {"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}
        data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Let me look."}}
        data: {"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"toolu","name":"find_definition","input":{}}}
        data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\\"name\\":"}}
        data: {"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":" \\"IsTrivia\\"}"}}
        data: {"type":"ping"}
        data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":42}}
        data: {"type":"message_stop"}
        """
    private let provider = ModelProvider.test(.anthropic)

    private func client(_ transport: FakeChatTransport, model: String = "claude-opus-5-6") -> AnthropicClient {
        AnthropicClient(provider: provider, model: model, key: "secret", transport: transport)
    }

    @Test func readsAndReturnsALookupWithItsReasoning() async throws {
        let transport = FakeChatTransport((200, lookupStream))
        let client = client(transport)
        var request = ModelRequest(system: "s", messages: [.user("q")])
        request.tools = tools
        let (events, reply) = try await collect(client.reply(to: request))
        #expect(events.contains(.text("Let me look.")))
        #expect(reply.message.lookups == [LookupCall(id: "toolu", name: "find_definition", arguments: #"{"name": "IsTrivia"}"#)])
        #expect(reply.usage == TokenUsage(input: 100, output: 42))
        #expect(transport.requests[0].url?.absoluteString == "https://api.example.com/v1/messages")
        #expect(transport.requests[0].value(forHTTPHeaderField: "x-api-key") == "secret")
        #expect(transport.requests[0].value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        #expect(try transport.body(0)["thinking"] == nil)

        request.messages += [reply.message, ModelMessage(role: .user, parts: [.lookupResult(LookupResult(callID: "toolu", text: "code"))])]
        let messages = try #require(client.body(for: request)["messages"]?.array)
        let content = try #require(messages[1]["content"]?.array)
        #expect(content[0] == ["type": "thinking", "thinking": "", "signature": "sig"])
        #expect(content[2]["input"] == ["name": "IsTrivia"])
        #expect(messages[2]["content"]?.array?.first?["tool_use_id"] == "toolu")

        // Another model does not get the reasoning.
        let other = try #require(self.client(transport, model: "claude-haiku-5-5").body(for: request)["messages"]?.array)
        #expect(other[1]["content"]?.array?.count == 2)
    }

    @Test func goesOnWithoutReasoningThatIsRefused() async throws {
        let answer = """
            data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}
            data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Yes."}}
            data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":2}}
            """
        let transport = FakeChatTransport((400, #"{"type":"error","error":{"type":"invalid_request_error","message":"thinking blocks"}}"#), (200, answer))
        let client = client(transport)
        let signed = ModelMessage(role: .assistant, parts: [
            .opaque(["type": "thinking", "thinking": "", "signature": "old"], author: "\(provider.id)/claude-opus-5-6"), .text("a"),
        ])
        let (_, reply) = try await collect(client.reply(to: ModelRequest(system: "", messages: [.user("q"), signed, .user("r")])))
        #expect(reply.message.text == "Yes.")
        #expect(try transport.body(0)["messages"]?.array?[1]["content"]?.array?.count == 2)
        #expect(try transport.body(1)["messages"]?.array?[1]["content"]?.array?.count == 1)
    }

    @Test func aStreamThatBreaksOffIsAFailure() async {
        let stream = lookupStream.components(separatedBy: "\n").dropLast(2).joined(separator: "\n")
        await #expect(throws: ModelError.interrupted) {
            try await collect(client(FakeChatTransport((200, stream))).reply(to: ModelRequest(system: "", messages: [])))
        }
    }

    @Test func listsModelsWithTheirContext() async throws {
        let transport = FakeChatTransport((200, #"{"data":[{"id":"claude-opus-5-6","max_input_tokens":1000000}]}"#))
        let models = try await ModelProvider.models(at: provider.address, format: .anthropic, key: "k", transport: transport)
        #expect(models == [ModelInfo(id: "claude-opus-5-6", contextTokens: 1_000_000)])
    }
}
