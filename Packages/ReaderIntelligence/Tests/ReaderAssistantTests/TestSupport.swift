import Foundation
@testable import ReaderAssistant

/// Answers each request with the next prepared response, and records the requests.
final class FakeChatTransport: ChatTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [(Int, String)]
    private var sent: [URLRequest] = []

    init(_ responses: (Int, String)...) { self.responses = responses }

    var requests: [URLRequest] { lock.withLock { sent } }

    func body(_ index: Int) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: requests[index].httpBody ?? Data())
    }

    func send(_ request: URLRequest) async throws -> ChatResponse {
        let (status, text) = lock.withLock {
            sent.append(request)
            return responses.isEmpty ? (500, "") : responses.removeFirst()
        }
        return ChatResponse(status: status, lines: AsyncThrowingStream { continuation in
            for line in text.split(separator: "\n") { continuation.yield(String(line)) }
            continuation.finish()
        })
    }
}

/// Gives prepared replies, and records what it was asked.
final class FakeModel: ChatModel, @unchecked Sendable {
    enum Step {
        case reply(ModelReply)
        case failure(ModelError)
        /// Writes some text and then waits until it is stopped.
        case hang(String)
    }

    let contextTokens: Int?
    let supportsLookups: Bool
    private let lock = NSLock()
    private var steps: [Step]
    private var asked: [ModelRequest] = []

    init(contextTokens: Int? = 100_000, supportsLookups: Bool = true, _ steps: Step...) {
        self.contextTokens = contextTokens
        self.supportsLookups = supportsLookups
        self.steps = steps
    }

    var requests: [ModelRequest] { lock.withLock { asked } }

    func reply(to request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        let step = lock.withLock {
            asked.append(request)
            // The last step repeats, for a model that never comes to an end.
            return steps.count > 1 ? steps.removeFirst() : steps[0]
        }
        return AsyncThrowingStream { continuation in
            switch step {
            case .reply(let reply):
                if !reply.message.text.isEmpty { continuation.yield(.text(reply.message.text)) }
                continuation.yield(.reply(reply))
                continuation.finish()
            case .failure(let error): continuation.finish(throwing: error)
            case .hang(let text): continuation.yield(.text(text))
            }
        }
    }

    static func text(_ text: String) -> Step {
        .reply(ModelReply(
            message: ModelMessage(role: .assistant, parts: [.text(text)]), usage: TokenUsage(input: 10, output: 5)
        ))
    }

    static func lookup(_ name: String, _ arguments: String, id: String = "1") -> Step {
        .reply(ModelReply(
            message: ModelMessage(role: .assistant, parts: [.lookup(LookupCall(id: id, name: name, arguments: arguments))]),
            usage: TokenUsage(input: 20, output: 2)
        ))
    }
}

struct FakeLookups: CodeLookups {
    func definition(of name: String, in file: String?, characterLimit: Int) async -> LookupAnswer {
        LookupAnswer("bool \(name)() => true;", files: ["Trivia.cs"])
    }

    func search(for name: String, characterLimit: Int) async -> LookupAnswer { .nothing("Nothing is named \(name).") }

    func file(at path: String, from line: Int, characterLimit: Int) async -> LookupAnswer {
        LookupAnswer("\(path) from \(line)", files: [path])
    }
}

extension ModelProvider {
    static func test(_ format: Format, contextTokens: Int? = nil) -> ModelProvider {
        ModelProvider(
            name: "Test", format: format, address: URL(string: "https://api.example.com/v1")!, contextTokens: contextTokens
        )
    }
}

func collect(_ stream: AsyncThrowingStream<ModelEvent, any Error>) async throws -> (events: [ModelEvent], reply: ModelReply) {
    var events: [ModelEvent] = []
    for try await event in stream { events.append(event) }
    guard case .reply(let reply)? = events.last else { throw ModelError.unreadableReply }
    return (events, reply)
}
