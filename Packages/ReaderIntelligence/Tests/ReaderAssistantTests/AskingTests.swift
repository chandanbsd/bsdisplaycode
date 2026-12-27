import Foundation
import Testing
@testable import ReaderAssistant

private let source = (1...200).map { "let value\($0) = \($0)" }.joined(separator: "\n") + "\n"

@Suite struct CodeExcerptTests {
    @Test func takesAWholeShortFile() {
        let excerpt = CodeExcerpt(of: "a\nb\n", around: 1...Int.max, characterLimit: 1000)
        #expect(excerpt.text == "1| a\n2| b")
        #expect(excerpt.isWhole)
    }

    @Test func growsAroundTheLinesInQuestion() {
        let excerpt = CodeExcerpt(of: source, around: 100...101, characterLimit: 600)
        #expect(!excerpt.isWhole)
        #expect(excerpt.lines.contains(90) && excerpt.lines.contains(110))
        #expect(excerpt.text.count <= 600)
        #expect(excerpt.text.contains("100| let value100 = 100"))
    }

    @Test func usesTheRoomOnTheOtherSideAtAnEnd() {
        let excerpt = CodeExcerpt(of: source, around: 200...200, characterLimit: 600)
        #expect(excerpt.lines.upperBound == 200)
        #expect(excerpt.lines.count > 15)
    }

    @Test(arguments: ["", "\n", String(repeating: "x", count: 100_000)])
    func survivesOddFiles(text: String) {
        let excerpt = CodeExcerpt(of: text, around: 5...9, characterLimit: 100)
        #expect(excerpt.lines == 1...1)
        #expect(excerpt.text.count < 120)
    }
}

@Suite struct CodeAnchorTests {
    private let code = "func a() {\n    run()\n}\n\nfunc b() {\n    run()\n}\n"

    @Test func staysWhereItIs() { #expect(CodeAnchor(lines: 6...6, in: code).locate(in: code) == 6...6) }

    @Test func followsCodeThatMoved() {
        let anchor = CodeAnchor(lines: 5...7, in: code)
        #expect(anchor.locate(in: "import x\n\n" + code) == 7...9)
        #expect(anchor.locate(in: code.replacingOccurrences(of: "    ", with: "\t")) == 5...7)
    }

    @Test func tellsEqualLinesApartByTheirNeighbors() {
        let anchor = CodeAnchor(lines: 6...6, in: code)
        #expect(anchor.locate(in: "func b() {\n    run()\n}\n" + "func a() {\n    run()\n}\n") == 2...2)
    }

    @Test func givesUpOnCodeThatChanged() {
        #expect(CodeAnchor(lines: 5...7, in: code).locate(in: code.replacingOccurrences(of: "func b", with: "func c")) == nil)
        #expect(CodeAnchor(lines: 1...1, in: code).locate(in: "") == nil)
    }

    @Test func doesNotMistakeOneBraceForAnother() {
        #expect(CodeAnchor(lines: 3...3, in: code).locate(in: "struct S {\n}\n") == nil)
    }
}

@Suite struct SecretFilesTests {
    @Test(arguments: [".env", "app/.env.local", "prod.env", "certs/server.pem", ".npmrc", "config/secrets.yaml", "AuthKey_1.p8", "terraform.tfstate"])
    func knowsFilesWithSecrets(path: String) { #expect(SecretFiles.contains(path)) }

    @Test(arguments: [".env.example", "environment.ts", "Lexer.cs", "keyboard.swift", "secretary.py", "src/Secrets/Store.cs", "key"])
    func leavesOtherFilesAlone(path: String) { #expect(!SecretFiles.contains(path)) }
}

@Suite struct QuestionPromptTests {
    @Test func namesTheLinesAndTheSelection() {
        let subject = CodeSubject(path: "src/Lexer.cs", anchor: CodeAnchor(lines: 42...42, in: source), selection: "value42")
        let (message, excerpt) = QuestionPrompt.opening("Why?", about: subject, source: source, characterLimit: 900)
        #expect(message.text.contains("File: src/Lexer.cs\nLines \(excerpt.lines.lowerBound) to"))
        #expect(message.text.contains("about line 42, and there about this part:\n```\nvalue42\n```"))
        #expect(message.text.hasSuffix("Question: Why?"))
        #expect(subject.title == "Lexer.cs · line 42")
    }

    @Test func codeCannotEndItsFence() {
        let (message, _) = QuestionPrompt.opening("?", about: CodeSubject(path: "a.md"), source: "```\n````\n", characterLimit: 900)
        #expect(message.text.contains("`````\n1| ```"))
    }

    @Test func leavesOutTheMiddleOfALongConversation() {
        let budget = ContextBudget(contextTokens: 1024)
        let long = String(repeating: "x", count: 900)
        let messages = (1...4).flatMap { [ModelMessage.user("\($0)" + long), ModelMessage(role: .assistant, parts: [.text("a")])] }
        let (kept, isWhole) = budget.fit(messages)
        #expect(!isWhole)
        #expect(kept.first == messages.first)
        #expect(kept.last == messages.last)
        #expect(ContextBudget.size(of: kept) <= budget.request)
        #expect(budget.fit(Array(messages.prefix(2))).isWhole)
    }
}

@Suite @MainActor struct QuestionRunnerTests {
    private func conversation(_ question: String = "What does IsTrivia check?") -> Conversation {
        var conversation = Conversation(subject: CodeSubject(path: "Lexer.cs"))
        conversation.exchanges = [Exchange(question: question, prompt: .user(question), model: "m", wasSent: true)]
        return conversation
    }

    private func run(_ model: FakeModel, lookups: (any CodeLookups)? = FakeLookups(), on conversation: Conversation? = nil) async -> Exchange {
        var last: Exchange?
        await QuestionRunner(model: model, lookups: lookups).answer(conversation ?? self.conversation()) { exchange, _ in last = exchange }
        return last!
    }

    @Test func looksUpCodeAndThenAnswers() async {
        let model = FakeModel(FakeModel.lookup("find_definition", #"{"name":"IsTrivia"}"#), FakeModel.text("Always true."))
        let exchange = await run(model)
        #expect(exchange.answer == "Always true.")
        #expect(exchange.files == ["Trivia.cs"])
        #expect(exchange.usage == TokenUsage(input: 30, output: 7))
        #expect(exchange.failure == nil && exchange.notes.isEmpty)
        #expect(exchange.replies.map(\.role) == [.assistant, .user, .assistant])
        #expect(model.requests[1].messages.last?.parts == [.lookupResult(LookupResult(callID: "1", text: "bool IsTrivia() => true;"))])
    }

    @Test func asksAgainWithoutLookupsWhenTheModelHasNone() async {
        let model = FakeModel(.failure(.lookupsUnsupported), FakeModel.text("From this file."))
        let exchange = await run(model)
        #expect(exchange.answer == "From this file.")
        #expect(exchange.notes == [.withoutLookups])
        #expect(model.requests.map(\.tools.count) == [3, 0])
    }

    @Test func stopsAModelThatNeverStopsLooking() async {
        let model = FakeModel(FakeModel.lookup("read_file", #"{"path":"a.cs"}"#))
        let exchange = await run(model)
        #expect(model.requests.count == QuestionRunner.maxLookups + 1)
        #expect(model.requests.last?.allowsLookups == false)
        #expect(exchange.notes == [.lookupLimit])
        // Every lookup has its result, so the conversation can go on.
        #expect(exchange.replies.last?.isLookupResult == true)
    }

    @Test func givesLookupsNoMoreRoomThanTheModelHas() async {
        var conversation = conversation()
        conversation.exchanges[0] = Exchange(question: "?", prompt: .user(String(repeating: "x", count: 2200)), model: "m", wasSent: true)
        let model = FakeModel(contextTokens: 1024, FakeModel.text("Short."))
        _ = await run(model, on: conversation)
        #expect(model.requests[0].allowsLookups == false)
    }

    @Test(arguments: [#"{"path":"config/.env"}"#, #"{"path":".env.production"}"#])
    func doesNotReadSecrets(arguments: String) async {
        let model = FakeModel(FakeModel.lookup("read_file", arguments), FakeModel.text("I cannot."))
        let exchange = await run(model)
        #expect(exchange.files.isEmpty)
        guard case .lookupResult(let result)? = exchange.replies[1].parts.first else { Issue.record("No result"); return }
        #expect(result.isError && result.text.contains("secrets"))
    }

    @Test(arguments: [("read_file", "{"), ("read_file", "{}"), ("delete_file", #"{"path":"a"}"#), ("find_definition", #"{"name":" "}"#)])
    func tellsTheModelWhatIsWrongWithACall(name: String, arguments: String) async {
        let exchange = await run(FakeModel(FakeModel.lookup(name, arguments), FakeModel.text("Done.")))
        guard case .lookupResult(let result)? = exchange.replies[1].parts.first else { Issue.record("No result"); return }
        #expect(result.isError)
        #expect(exchange.answer == "Done.")
    }

    @Test func keepsWhatWasWrittenWhenStopped() async throws {
        let model = FakeModel(.hang("It skips"))
        let conversation = conversation()
        var last: Exchange?
        let task = Task { await QuestionRunner(model: model, lookups: nil).answer(conversation) { exchange, _ in last = exchange } }
        while last?.answer != "It skips" { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        await task.value
        #expect(last?.notes.contains(.stopped) == true)
        #expect(last?.failure == nil)
        #expect(last?.replies.map(\.text) == ["It skips"])
    }

    @Test func reportsAFailure() async {
        let exchange = await run(FakeModel(.failure(.keyRefused)))
        #expect(exchange.failure == ModelError.keyRefused.localizedDescription)
    }
}

@Suite struct ConversationStoreTests {
    private let store = ConversationStore(directory: .temporaryDirectory.appending(path: "conversations-\(UUID())"))

    private func conversation(_ question: String) -> Conversation {
        var conversation = Conversation(subject: CodeSubject(path: "a.cs", anchor: CodeAnchor(lines: 2...3, in: source)))
        var exchange = Exchange(question: question, prompt: .user(question), model: "m", wasSent: true)
        exchange.replies = [ModelMessage(role: .assistant, parts: [
            .opaque(["type": "thinking", "n": 1], author: "x"), .lookup(LookupCall(id: "1", name: "read_file", arguments: "{}")),
        ])]
        conversation.exchanges = [exchange]
        return conversation
    }

    @Test func savesAndDeletes() async throws {
        #expect(await store.isEmpty)
        let first = conversation("one")
        let second = conversation("two")
        try await store.save(first, of: "folder//a")
        try await store.save(second, of: "folder//a")
        try await store.save(first, of: "folder//b")
        #expect(await store.conversations(of: "folder//a") == [second, first])
        try await store.delete(first.id, of: "folder//a")
        #expect(await store.conversations(of: "folder//a") == [second])
        try await store.deleteAll(of: "folder//a")
        #expect(await store.conversations(of: "folder//a").isEmpty)
        #expect(await store.conversations(of: "folder//b") == [first])
        try await store.deleteAll()
        #expect(await store.isEmpty)
    }
}
