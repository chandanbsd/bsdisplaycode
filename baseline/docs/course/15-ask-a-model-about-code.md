# Ask a model about code
covers: turning on AI features, asking a language model about a line, a selection or a file, agreeing to who gets the code, letting the model look up more of it, and keeping the conversation

## The flow

```mermaid
flowchart TD
    Entry[Line number, selection, Ask or Chat] --> Subject[CodeSubject: file, lines, selection]
    Subject --> Panel[Chat panel with the code]
    Panel --> Question[Question]
    Question --> Agreed{Everything agreed to?}
    Agreed -->|Not yet| Confirm[Send Code?]
    Confirm -->|Send| Agreed
    Agreed -->|Yes| Fit[ContextBudget fits code and messages into the model's room]
    Fit --> Client{Which ChatModel?}
    Client -->|Provider| HTTP[Stream over HTTP]
    Client -->|On the iPad| Apple[Apple's FoundationModels]
    HTTP --> Reply{Text or lookups?}
    Apple --> Answer[Answer in the panel]
    Reply -->|Text| Answer
    Reply -->|Lookups| Look[ProjectLookups reads the project]
    Look --> Fit
    Answer --> Save[One JSON file for the conversation]
```

Notice the loop: a model that needs to see more code asks for it, and every round sends the whole conversation again. Architecture flows: [asking](../architecture/README.md#ask-a-model-about-code), [agreeing](../architecture/README.md#agree-to-who-gets-the-code)

## Walkthrough

1. Nothing of this shows until **AI Features** is on in **Settings**. `AssistantSettings` keeps each choice in user defaults. Swift calls `didSet` after a property changes, so storing it needs no save button:

   ```swift
   var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Key.isEnabled) } }
   ```

   API keys go to the *Keychain*, the encrypted store of iPadOS for passwords. `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` keeps them on this iPad. [Settings](../../../App/Services/Assistant/AssistantSettings.swift), [keys](../../../App/Services/Assistant/ProviderKeys.swift)
2. Line numbers are part of the text, so a tap on one has to be told apart from a tap on code. A gesture recognizer on the text view accepts only touches in the gutter. `NumberedSource` knows where each line starts once numbers stand in front of all of them:

   ```swift
   public func shownStart(ofLine line: Int) -> Int { lineStarts[line - 1] + (line - 1) * gutterWidth }
   ```

   The same type takes the numbers out of a selection before it is sent. The **Ask** item in the menu of a selection comes from a method of `UITextViewDelegate`. [Code view](../../../App/Views/Reading/CodeTextView.swift), [numbered source](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/NumberedSource.swift)
3. The place becomes a `CodeSubject`. Its `CodeAnchor` keeps the text of the lines and not only their numbers. When the file changes, `locate` finds the same text again, and of several equal places the one between the same neighbors wins:

   ```swift
   if let best, (best.neighbors, -best.distance) >= (neighbors, -distance) { continue }
   ```

   Swift compares tuples from left to right, so distance decides only between places with as many matching neighbors. The dot beside a line number stands where `locate` finds the code of a conversation. [Anchor](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/CodeAnchor.swift)
4. A second place in an open conversation can join it or start a new one, and the reader chooses. Each place that joins is a `CodePlace` with up to 84,000 characters of its file, as they are at that moment. [Conversation](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/Conversation.swift)
5. Before a question goes to a provider, `AssistantSession.ask` collects everything the reader has to agree to and shows it in one alert. The request takes the whole conversation along, so code that only another model was asked about counts too. Each exchange keeps the address of its `recipient`, and `Conversation` finds what came after the last one that went the same way:

   ```swift
   public var exchangesStillOnDevice: [Exchange] { exchanges(afterLast: \.wasSent) }

   /// The questions that a provider has not received yet, with their code.
   public func exchanges(notSentTo recipient: URL) -> [Exchange] { exchanges(afterLast: { $0.recipient == recipient }) }
   ```

   Both pass a function to `exchanges(afterLast:)`. The key path `\.wasSent` stands for one that reads the property, and the closure in braces compares the address, with `$0` as its argument. The first list decides whether the alert says that the conversation leaves the iPad. The second, with the code added to the question, is searched for files that may hold secrets. The warning names all of them and the provider. **Send** calls `accept`, which records the agreement and asks again as confirmed. The provider remembers which address was agreed to, and a changed one is not approved:

   ```swift
   public var isApproved: Bool { approvedAddress == address }
   ```

   [Session](../../../App/Model/AssistantSession.swift), [conversation](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/Conversation.swift), [provider](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ModelProvider.swift)
6. A model's room is stated in *tokens*, the pieces of words it reads. `ContextBudget` counts three characters for each and divides the room:

   | For | Share of the room |
   | --- | --- |
   | Code of one place | 35% |
   | Code of several places together | 45%, and one that needs less leaves more to the others |
   | One lookup | 15%, at most 16,000 characters |
   | Everything sent | 75%, so that the answer has room |

   The lines in question are taken first, then lines around them on both sides. When earlier messages do not fit, old lookups go first and the last answer goes last. [Budget](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/QuestionPrompt.swift), [excerpt](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/CodeExcerpt.swift)
7. `QuestionRunner` is the loop. A model's reply is an `AsyncThrowingStream`, a sequence whose elements arrive over time, and `for try await` waits for each:

   ```swift
   for try await event in model.reply(to: request) {
       switch event {
       case .thinking: update(exchange, true)
       case .text(let text):
           partial += text
   ```

   Every step hands over an exchange from which the conversation could go on. A lookup is therefore added only together with its result. [Runner](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/QuestionRunner.swift)
8. The runner knows only the protocol `ChatModel`. `OpenAIClient` and `AnthropicClient` turn the same `ModelMessage` values into the JSON of their format. Some models want their own reasoning back after a lookup. It is kept as `.opaque`, with its author, and goes back only to the model that wrote it. [Messages](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ModelMessage.swift), [Anthropic client](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/AnthropicClient.swift)
9. Both formats stream *server-sent events*: lines that start with `data:` and hold JSON. `NetworkTransport` checks the address before each request. A server can answer with a redirect, and `URLSession` asks its delegate where to go. `nil` means nowhere:

   ```swift
   public func urlSession(
       _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
       newRequest request: URLRequest
   ) async -> URLRequest? { nil }
   ```

   [Transport](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/ChatTransport.swift)
10. Apple's model needs iPadOS 26, while the app runs from iPadOS 18. `@available` marks the type, and the compiler accepts a use of it only behind `if #available(iOS 26, *)`. `#if canImport(FoundationModels)` leaves the file out where the SDK has no such framework. [On-device client](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Models/OnDeviceClient.swift)
11. A lookup arrives as a tool name with JSON arguments. `find_definition` goes the way of **Go to Definition**: Roslyn for C#, the workspace index for other languages. `search_names` reads files of the same type for whole words. Anything wrong with a call goes back to the model as text, so that it can try again. [Lookups](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/CodeLookups.swift), [project lookups](../../../App/Services/Assistant/ProjectLookups.swift)
12. The answer being written is `live`, apart from its conversation. `@Observable` redraws the views that read a changed property, so each new word redraws the chat and not the code with its dots. `AnswerText` splits the Markdown into blocks and draws them with SwiftUI. The environment value `openURL` is replaced, so that a tapped link is shown in full before it opens. [Chat panel](../../../App/Views/Assistant/ChatPanel.swift), [answer](../../../App/Views/Assistant/AnswerText.swift)
13. After each answer `ConversationStore` writes the conversation as one JSON file. `.atomic` replaces the old file in one step, and `.completeFileProtectionUnlessOpen` encrypts it while the iPad is locked. [Store](../../../Packages/ReaderIntelligence/Sources/ReaderAssistant/Asking/ConversationStore.swift)
14. The panel takes 36% of the reading area, between 320 and 420 points. If less than 400 points would be left for code, or 720 for two files side by side, the screen first closes the sidebar. If that is not enough, the panel lies over the code. [Layout](../../../App/Views/Reading/ReadingArea.swift), [screen](../../../App/Views/ReaderScreen.swift)

## Alternatives and why this one

- Each provider's own library could be used in place of plain HTTP. `inferred`: two small clients cover most providers and local servers, and the package keeps having no dependencies.
- A conversation could remember line numbers alone. The text is kept so that the lines can be found again after the file has changed, as the comment on `CodeAnchor` says.
- Answers could be shown in the web view that shows Markdown files. They are drawn without one so that nothing in them can load anything, as the comment on `AnswerText` says.
- A model could be given the whole project. It gets the file in question and tools to ask for more. `ContextBudget` states a reason for its limit: more is slow, costs more and seldom helps.
- Code could be sent without asking. [ADR 0002](../../adr/0002-source-leaves-only-when-asked.md) rules that out: people read private code, and what has been sent cannot be taken back.

## Pitfalls and failure modes

- A server such as Ollama cuts off the start of a request that is longer than the size it was started with, without an error. The start is the code. **Context Size** in the provider's settings must not be larger than the server's.
- **Try Again** puts a new exchange in place of the last one, with a new `recipient`. After a retry with another provider or Apple's model, the first provider counts as not having received that question, and the reader can be warned about the same files again.
- Conversations saved before `recipient` was kept do not say who got them, so their secret files are warned about once more.
- An exchange counts as sent from the moment a provider is asked, also if the request fails. Another provider that was agreed to earlier then gets the conversation without a new question, unless it would receive a file that may hold secrets for the first time.
- A model can ignore that no more lookups are allowed. After ten, or without room, it gets one last request without tools.
- With **Conversation History** off, a conversation that was saved before stays saved, but its new answers are not written.
- A lookup of a library name can download the library, as following the name would.
- Line `}` is everywhere, so a conversation about such a line counts as changed unless both neighbors are the same too.
- Two files of one library with the same name, such as two `mod.rs`, count as one file.
- `LiveModelTests` runs only when `READER_LIVE_MODELS` names models of a local Ollama. The other tests use a transport and a model made for them, so they do not show that a real provider accepts the requests.

## Practice

- Trace a first question about `.env` to a provider that was never asked before. Expected answer: one alert with the warning about the file and with who gets the code, and a request only after **Send**.
- Trace a conversation in which an agreed provider answered first, Apple's model was then asked about `.env`, and a follow-up goes to the provider. Expected answer: one alert that names `.env` and says that all of the conversation will be sent.
- Go on from there with a question to a second provider that was also agreed to earlier. Expected answer: one alert that names `.env` and the second provider, and nothing about leaving the iPad, because the first provider already has the conversation. A further question to either of them brings no alert.
- Trace a conversation about line 40 after three lines were added at the top of the file, when both are opened again. Expected answer: `locate` finds the text at line 43, and the dot and the title are there.
- Trace two lookups in one reply when nine were already made. Expected answer: the first is run, the second gets **No more lookups are possible**, and both results go back in one message.
- Turn AI off while an answer is being written. Expected answer: the next update finds that the provider is no longer allowed, `stop` cancels the task, and the text so far stays with the note **Stopped.**
