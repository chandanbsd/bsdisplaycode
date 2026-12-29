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

    @Test func readsFromALineOn() {
        let excerpt = CodeExcerpt(of: source, from: 150, characterLimit: 300)
        #expect(excerpt.lines.lowerBound == 150 && excerpt.lines.upperBound < 170)
        #expect(CodeExcerpt(of: source, from: 199, characterLimit: 300).lines == 199...200)
        #expect(CodeExcerpt(of: source, from: 999, characterLimit: 300).lines == 200...200)
    }

    @Test(arguments: ["", "\n", String(repeating: "x", count: 100_000)])
    func survivesOddFiles(text: String) {
        let excerpt = CodeExcerpt(of: text, around: 5...9, characterLimit: 100)
        #expect(excerpt.lines == 1...1)
        #expect(excerpt.text.count < 120)
    }
}

@Suite struct ConversationTests {
    private func conversation(_ wasSent: Bool...) -> Conversation {
        var conversation = Conversation(subject: CodeSubject(path: "a.cs"))
        conversation.exchanges = wasSent.enumerated().map { Exchange("\($0)", model: "m", wasSent: $1) }
        return conversation
    }

    @Test func knowsWhatHasNotLeftTheDevice() {
        #expect(conversation().exchangesStillOnDevice.isEmpty)
        #expect(conversation(false, false).exchangesStillOnDevice.map(\.question) == ["0", "1"])
        // The earlier answer from a provider does not cover what the iPad answered after it.
        #expect(conversation(true, false).exchangesStillOnDevice.map(\.question) == ["1"])
        // The second question took the first one along.
        #expect(conversation(false, true).exchangesStillOnDevice.isEmpty)
        #expect(conversation(false, true, false).exchangesStillOnDevice.map(\.question) == ["2"])
    }

    @Test func knowsWhatAProviderHasNotReceived() throws {
        let own = URL(string: "http://localhost:11434/v1")!, company = URL(string: "https://api.example.com/v1")!
        var conversation = Conversation(subject: CodeSubject(path: ".env"))
        conversation.exchanges = [
            Exchange("0", model: "m", wasSent: true, to: own), Exchange("1", model: "m", wasSent: false),
            Exchange("2", model: "m", wasSent: true, to: company), Exchange("3", model: "m", wasSent: true, to: own),
        ]
        #expect(conversation.exchanges(notSentTo: own).isEmpty)
        // The third question took the first two along.
        #expect(conversation.exchanges(notSentTo: company).map(\.question) == ["3"])
        conversation.exchanges.removeLast(2)
        #expect(conversation.exchanges(notSentTo: company).map(\.question) == ["0", "1"])

        let saved = try JSONDecoder().decode(Conversation.self, from: JSONEncoder().encode(conversation))
        #expect(saved.exchanges(notSentTo: own).map(\.question) == ["1"])
        // Nobody knows who received what was asked before this was kept.
        #expect(self.conversation(true).exchanges(notSentTo: own).count == 1)
    }
}

@Suite struct NumberedSourceTests {
    /// Shown as `1  ab\n2  c😀d\n3  `.
    private let numbered = NumberedSource("ab\r\nc😀d\n")

    @Test func knowsItsLines() {
        #expect(numbered.lineStarts == [0, 4, 9])
        #expect(numbered.gutterWidth == 3)
        #expect([0, 3, 4, 8, 9, 50].map(numbered.line(at:)) == [1, 1, 2, 2, 3, 3])
        #expect([1, 2, 3].map(numbered.shownStart(ofLine:)) == [0, 7, 15])
    }

    @Test func tellsTheGutterFromTheCode() {
        #expect([0, 2, 3, 6, 7, 9, 10, 15, 18].map(numbered.gutterLine(atShown:)) == [1, 1, nil, nil, 2, 2, nil, 3, nil])
        #expect(NumberedSource("a\nb", hasGutter: false).gutterLine(atShown: 0) == nil)
    }

    @Test func leavesTheGutterOutOfASelection() {
        // From `b` through the second line's number to its first letter.
        #expect(numbered.sourceRange(ofShown: NSRange(location: 4, length: 7)) == NSRange(location: 1, length: 4))
        // Only a line number.
        #expect(numbered.sourceRange(ofShown: NSRange(location: 7, length: 2)) == NSRange(location: 4, length: 0))
        #expect(numbered.sourceRange(ofShown: NSRange(location: 0, length: 99)) == NSRange(location: 0, length: 9))
        #expect(NumberedSource("a\nb", hasGutter: false).sourceRange(ofShown: NSRange(location: 1, length: 2)) == NSRange(location: 1, length: 2))
    }
}

@Suite struct SourceNamesTests {
    @Test(arguments: [("IsTrivia", "IsTrivia"), ("Lexer.IsTrivia(c)", "IsTrivia"), ("std::vector<int>", "vector"), ("a?.b", "b"), ("()", "")])
    func takesTheLastPart(name: String, expected: String) { #expect(SourceNames.simple(name) == expected) }

    @Test func findsWholeWords() {
        #expect(SourceNames.offsets(of: "run", in: "😀run rerun run_ run()", limit: 9) == [2, 17])
        #expect(SourceNames.offsets(of: "", in: "a", limit: 9).isEmpty)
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
    private func text(_ exchange: Exchange, contextTokens: Int = 100_000) -> String {
        QuestionPrompt.message(exchange, showing: ContextBudget(contextTokens: contextTokens).show(exchange.places)).text
    }

    @Test func namesTheLinesAndTheSelection() {
        let subject = CodeSubject(path: "src/Lexer.cs", anchor: CodeAnchor(lines: 42...42, in: source), selection: "value42")
        let text = text(Exchange("Why?", about: [CodePlace(subject, source: source)], model: "m", wasSent: true), contextTokens: 1024)
        #expect(text.contains("File: src/Lexer.cs\nLines "))
        #expect(text.contains("about line 42, and there about this part:\n```\nvalue42\n```"))
        #expect(text.hasSuffix("Question: Why?"))
        #expect(subject.title == "Lexer.cs · line 42")
    }

    @Test func codeCannotEndItsFence() {
        let place = CodePlace(CodeSubject(path: "a.md"), source: "```\n````\n")
        #expect(text(Exchange("?", about: [place], model: "m", wasSent: true)).contains("`````\n1| ```"))
    }

    @Test func aQuestionAloneIsSentAsItIs() {
        #expect(text(Exchange("And why?", model: "m", wasSent: true)) == "And why?")
    }
}

@Suite struct ContextBudgetTests {
    private let small = ContextBudget(contextTokens: 4096)
    private let large = ContextBudget(contextTokens: 200_000)
    private let long = (1...2000).map { "let value\($0) = \($0)" }.joined(separator: "\n")

    private func place(_ line: Int?, in path: String = "a.swift", _ source: String) -> CodePlace {
        CodePlace(CodeSubject(path: path, anchor: line.map { CodeAnchor(lines: $0...$0, in: source) }), source: source)
    }

    private func code(_ shown: ContextBudget.Shown?) -> CodeExcerpt? { if case .code(let code)? = shown { code } else { nil } }

    private func exchange(_ question: String, about places: [CodePlace] = [], answer: String, lookup: Int = 0) -> Exchange {
        var exchange = Exchange(question, about: places, model: "m", wasSent: true)
        exchange.answer = answer
        if lookup > 0 {
            exchange.replies = [
                ModelMessage(role: .assistant, parts: [.lookup(LookupCall(id: "1", name: "read_file", arguments: "{}"))]),
                ModelMessage(role: .user, parts: [.lookupResult(LookupResult(callID: "1", text: String(repeating: "l", count: lookup)))]),
            ]
        }
        exchange.replies.append(ModelMessage(role: .assistant, parts: [.text(answer)]))
        return exchange
    }

    @Test func aSmallerModelGetsLessOfTheSameCode() throws {
        let place = place(1000, long)
        let (much, little) = (try #require(code(large.show([place])[place.id])), try #require(code(small.show([place])[place.id])))
        #expect(much.isWhole && !little.isWhole)
        #expect(little.lines.contains(1000) && little.text.count <= small.characters * 35 / 100)
        #expect(little.text.hasPrefix("\(little.lines.lowerBound)| ") && little.text.contains("\n1000| let value1000"))
    }

    @Test func dividesTheRoomBetweenPlaces() throws {
        let places = [place(1000, long), place(3, in: "b.swift", "one\ntwo\nthree"), place(500, in: "c.swift", long)]
        let shown = small.show(places)
        #expect(code(shown[places[1].id])?.isWhole == true)
        let sizes = try places.map { try #require(code(shown[$0.id])).text.count }
        #expect(sizes.reduce(0, +) <= small.characters * 45 / 100)
        #expect(sizes[0] > 2000 && sizes[2] > 2000)
    }

    @Test func doesNotSendTheSameCodeTwice() {
        let places = [place(10, long), place(20, long), place(1900, long)]
        #expect(large.show(places)[places[1].id] == .above && large.show(places)[places[2].id] == .above)
        // Cut down for a small model, the first place no longer has the last line.
        #expect(small.show(places)[places[1].id] == .above)
        #expect(code(small.show(places)[places[2].id])?.lines.contains(1900) == true)
        // The file changed in between, so the same line numbers have other code.
        let changed = place(20, long.replacingOccurrences(of: "value20 ", with: "other "))
        #expect(code(large.show([places[0], changed])[changed.id]) != nil)
    }

    @Test func leavesOutOldLookupsBeforeAnswers() {
        let history = [exchange("one", about: [place(1000, long)], answer: "First answer.", lookup: 4000)]
        let (messages, isWhole) = small.messages(for: history + [Exchange("And?", model: "m", wasSent: true)], leaving: 2 * small.lookup)
        #expect(isWhole)
        #expect(messages.map(\.role) == [.user, .assistant, .user])
        #expect(messages[1].text == "First answer.")
        #expect(ContextBudget.size(of: messages) + 2 * small.lookup <= small.request)
        // With room for it, everything stays.
        #expect(large.messages(for: history + [Exchange("And?", model: "m", wasSent: true)]).messages.count == 5)
    }

    @Test func leavesOutTheOldestQuestionsAndKeepsTheCode() {
        let history = (1...8).map { exchange("question \($0)", about: $0 == 1 ? [place(1000, long)] : [], answer: String(repeating: "\($0)", count: 1500)) }
        let (messages, isWhole) = small.messages(for: history + [Exchange("And?", model: "m", wasSent: true)])
        #expect(!isWhole)
        #expect(messages.first?.text.contains("1000| let value1000") == true)
        #expect(messages.dropLast().last?.text == String(repeating: "8", count: 1500))
        #expect(ContextBudget.size(of: messages) <= small.request)
    }

    @Test func keepsTheBeginningOfALongLastAnswer() {
        let history = [exchange("one", about: [place(1000, long)], answer: String(repeating: "a", count: 9000))]
        let (messages, isWhole) = small.messages(for: history + [Exchange("And?", model: "m", wasSent: true)], leaving: 2 * small.lookup)
        #expect(!isWhole)
        #expect(messages[1].text.hasSuffix("a…") && messages[1].text.count > 3000)
        #expect(ContextBudget.size(of: messages) <= small.request + 1)
    }
}

@Suite @MainActor struct QuestionRunnerTests {
    private func conversation(_ question: String = "What does IsTrivia check?") -> Conversation {
        var conversation = Conversation(subject: CodeSubject(path: "Lexer.cs"))
        conversation.exchanges = [Exchange(question, model: "m", wasSent: true)]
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
        // The lookups, one more that is refused, and a last request without tools.
        #expect(model.requests.count == QuestionRunner.maxLookups + 2)
        #expect(model.requests.last?.tools.isEmpty == true)
        #expect(exchange.notes == [.lookupLimit])
        // Without an answer there is a reason, and every lookup has its result, so the conversation can go on.
        #expect(exchange.failure != nil)
        #expect(exchange.replies.last?.isLookupResult == true)
    }

    /// Ollama lets a model ask for lookups although the request says not to. With little room that left a follow-up
    /// without any answer.
    @Test func getsAnAnswerFromAModelThatWantsToLookMore() async {
        var conversation = conversation(String(repeating: "x", count: 7600))
        conversation.exchanges[0].answer = ""
        let model = FakeModel(contextTokens: 4096, FakeModel.lookup("read_file", #"{"path":"a.cs"}"#), FakeModel.text("In simpler words."))
        let exchange = await run(model, on: conversation)
        #expect(model.requests.map(\.tools.count) == [3, 0])
        #expect(exchange.answer == "In simpler words." && exchange.failure == nil)
        #expect(exchange.notes == [.lookupLimit])
    }

    @Test func theLastRequestHasLookupsAsText() {
        let messages = [
            ModelMessage.user("Why?"),
            ModelMessage(role: .assistant, parts: [.opaque(["type": "thinking"], author: "x"), .lookup(LookupCall(id: "1", name: "read_file", arguments: "{}"))]),
            ModelMessage(role: .user, parts: [.lookupResult(LookupResult(callID: "1", text: "let a = 1"))]),
        ]
        #expect(messages.withoutTools == [.user("Why?"), .user("Looked up:\nlet a = 1")])
    }

    @Test func givesLookupsNoMoreRoomThanTheModelHas() async {
        var conversation = conversation()
        conversation.exchanges[0] = Exchange(String(repeating: "x", count: 7500), model: "m", wasSent: true)
        let model = FakeModel(contextTokens: 4096, FakeModel.text("Short."))
        _ = await run(model, on: conversation)
        #expect(model.requests[0].allowsLookups == false)
    }

    @Test func refusesWhatCannotFit() async {
        var conversation = conversation()
        conversation.exchanges[0] = Exchange(String(repeating: "x", count: 13_000), model: "m", wasSent: true)
        let model = FakeModel(contextTokens: 4096, FakeModel.text("Short."))
        let exchange = await run(model, on: conversation)
        #expect(exchange.failure == ModelError.tooLong.localizedDescription)
        #expect(model.requests.isEmpty)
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

    /// Such as when AI is turned off while the model looks something up.
    @Test func sendsNothingMoreOnceStopped() async {
        let model = FakeModel(FakeModel.lookup("read_file", #"{"path":"a.cs"}"#))
        let conversation = conversation()
        var last: Exchange?
        let task = Task {
            await QuestionRunner(model: model, lookups: FakeLookups()).answer(conversation) { exchange, _ in
                last = exchange
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        await task.value
        #expect(model.requests.count == 1)
        #expect(last?.notes == [.stopped])
        // The lookup has its result, so the conversation can go on.
        #expect(last?.replies.last?.isLookupResult == true)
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
        var exchange = Exchange(question, model: "m", wasSent: true)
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
