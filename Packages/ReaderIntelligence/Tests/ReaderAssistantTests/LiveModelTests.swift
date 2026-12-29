import Foundation
import Testing
@testable import ReaderAssistant

private let models = ProcessInfo.processInfo.environment["READER_LIVE_MODELS"]?.split(separator: ",").map(String.init) ?? []

/// Asks real models on a local Ollama, one at a time. Off unless models are named:
/// `READER_LIVE_MODELS=qwen3.5:4b,gemma3:4b swift test --filter LiveModelTests`
@Suite(.enabled(if: !models.isEmpty), .serialized) @MainActor struct LiveModelTests {
    private struct Project: CodeLookups {
        static let trivia = "    static bool IsTrivia(char c) => c == ' ' || c == '#';"

        func definition(of name: String, in file: String?, characterLimit: Int) async -> LookupAnswer {
            name.contains("IsTrivia") ? LookupAnswer("src/Trivia.cs, line 3:\n3| \(Self.trivia)", files: ["src/Trivia.cs"])
                : .nothing("No declaration of \(name) was found.")
        }

        func search(for name: String, characterLimit: Int) async -> LookupAnswer {
            LookupAnswer("src/Trivia.cs:3: \(Self.trivia)", files: ["src/Trivia.cs"])
        }

        func file(at path: String, from line: Int, characterLimit: Int) async -> LookupAnswer {
            path.hasSuffix("Trivia.cs") ? LookupAnswer("3| \(Self.trivia)", files: ["src/Trivia.cs"]) : .nothing("There is no such file.")
        }
    }

    @Test(arguments: models) func answersAboutCode(model: String) async throws {
        let address = try ProviderAddress.url(from: "localhost:11434", format: .openAI)
        let transport = NetworkTransport()
        let known = try await ModelProvider.models(at: address, format: .openAI, key: nil, transport: transport)
        #expect(known.contains { $0.id == model })

        let source = "char Next()\n{\n    while (IsTrivia(_current)) Advance();\n    return _current;\n}\n"
        let subject = CodeSubject(path: "src/Lexer.cs", anchor: CodeAnchor(lines: 3...3, in: source))
        let question = "Which characters exactly does IsTrivia match? Look up its definition if you can."
        let provider = ModelProvider(name: "Ollama", format: .openAI, address: address)
        var conversation = Conversation(subject: subject)
        let runner = QuestionRunner(model: provider.client(for: model, key: nil, transport: transport), lookups: Project())
        // The follow-ups make sense only to a model that still has its own answer.
        for (index, question) in [question, "Say that again in simpler words", "How many characters is that?"].enumerated() {
            let places = index == 0 ? [CodePlace(subject, source: source)] : []
            var last = Exchange(question, about: places, model: model, wasSent: true)
            conversation.exchanges.append(last)
            await runner.answer(conversation) { exchange, _ in last = exchange }
            conversation.exchanges[index] = last
            print("LIVE \(model): \(question)\nnotes \(last.notes), files \(last.files), usage \(String(describing: last.usage)), failure \(last.failure ?? "none")\n\(last.answer)\n")
            #expect(last.failure == nil)
            #expect(!last.answer.isEmpty)
        }
        #expect(conversation.exchanges.allSatisfy { $0.usage != nil })
    }
}
