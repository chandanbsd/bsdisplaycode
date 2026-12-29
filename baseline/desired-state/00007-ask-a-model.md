# 00007 Ask a model about code
date: 2026-12-26

A reader can ask a language model about the code on screen and read the answer beside it. The model is Apple's, on the iPad, or one the reader brings: a provider they have a key for, or a server of their own. The whole feature is off until the reader turns it on, and the app stays a read-only code reader.

It is part of the first App Store release, 1.0. **Amended 2026-12-27:** before that it was planned for a later release, and the chat had no fixed place. What changed is marked in the decisions.

## End state

```mermaid
sequenceDiagram
    participant R as Reader
    participant A as App
    participant M as Chosen model
    R->>A: Tap line 42, "Why loop here?"
    A->>M: Question, the code and what is around it
    opt The model needs more code
        M-->>A: Asks for a definition or a file
        A->>M: That code, from the open project only
    end
    M-->>A: Answer
    A-->>R: Answer appears as it is written
```

*The app calls the model directly. Lookups happen inside the app and only read.*

### Turning it on

- [ ] Settings has an **AI features** switch, off by default. While it is off, no AI control appears anywhere in the reader and nothing is sent. Turning it off later hides saved conversations without deleting them.
- [ ] Settings has a **Conversation history** switch, available while AI features are on, and on by default.
- [ ] AI can be turned off for one repository or folder while it stays on for the rest.

### Models and providers

- [ ] The reader can use Apple's on-device model, any provider with an OpenAI-compatible API, and Anthropic. OpenAI, Anthropic, OpenRouter and Ollama are offered as presets. **Custom** takes an address.
- [ ] Several providers can be set up at once, and the chat has a menu to choose the model.
- [ ] Adding a provider checks the connection and lists its models. When the server gives no list, the reader types the model's name. The key is optional, for local servers.
- [ ] A server on the local network can be used, also over plain HTTP. Every other address must use HTTPS.
- [ ] The app still runs on iPadOS 18. The on-device model is offered only where iPadOS and the iPad support it, and otherwise the app says why it is missing.
- [ ] Keys are kept in the Keychain of that iPad only and never synced. A saved key is never shown again. It can be replaced or deleted. Changing a provider's address asks for the key and for permission again.

### Asking

- [ ] In source, the reader can ask about a line by tapping its number, about selected text from the selection menu, and about the whole file from the file header. Rendered Markdown and resource previews offer only the file. Markdown source has no line numbers, so it offers a selection or the file.
- [ ] The whole left margin beside a line reacts to the tap, and VoiceOver users have an equivalent action. Tapping a name still goes to its definition.
- [ ] A hint says once that line numbers can be tapped. It goes away for good when it is dismissed or a line is tapped.
- [ ] Before anything is sent, the chat shows what the question is about, such as `Lexer.cs · line 42`, how much of the file goes along, such as **Whole file, 208 lines** or **Lines 58–142 of 208**, and which model will get it.
- [ ] It suggests a few questions. For a line, one explains the line and one explains the method or type around it. **Where is this used?** is offered only with a model that can search the project.
- [ ] The answer appears as it is written, can be stopped, and can be followed by more questions. What was typed leaves the field when it is sent, also when it was dictated.
- [ ] A question that failed or was stopped can be asked again with one tap.

### Follow-up questions

```mermaid
flowchart TB
    Tap["Tap another line, select text<br/>or tap Ask on a file"] --> Open{"Does the open chat<br/>have questions?"}
    Open -->|No| Replace["The chat is about<br/>the new place"]
    Open -->|Yes| Choose{"Add to this chat<br/>or New chat?"}
    Choose -->|Add| Added["The new place joins<br/>the next question"]
    Choose -->|New| New["A new chat about<br/>the new place"]
```

*One chat can be about several places, so that a reader can ask how they work together.*

- [ ] A place that was added is shown with the next question, can be taken out again before sending, and gets a marker like the first one. It can be in another file.
- [ ] A line with a marker opens its own conversation, as before.
- [ ] A follow-up is sent with the code in question and the earlier questions and answers. When room is short, what was looked up for earlier questions goes first, and then the oldest questions with their answers. The chat says when questions were left out.
- [ ] Every question ends with an answer or with the reason why there is none, also with a small local model.
- [ ] A conversation can go on with a smaller model. It then gets less of the file instead of an error.

### Where the chat appears

```mermaid
flowchart TB
    Ask["Ask, or tap Chat in the toolbar"] --> Room{"Room for a column<br/>beside the code?"}
    Room -->|Yes| Panel["Side panel on the right,<br/>full height"]
    Room -->|Only without the file list| Close["The file list closes,<br/>then the side panel opens"]
    Room -->|No, narrow window| Over["The panel slides over<br/>the code from the right"]
```

*The chat is on the right in every layout, and it can always be hidden.*

- [ ] The chat is a panel on the right, in landscape, in portrait and in Split View. In Split View both files stay visible beside it.
- [ ] A toolbar button shows and hides it. Hiding keeps the conversation, what was typed and an answer that is being written. Without a conversation, the button opens a new one about the file on screen.
- [ ] When there is no room for the file list, the code and the chat, the file list closes. It comes back when the chat is hidden, if the chat closed it. The reader can still open it at any time.
- [ ] Following a definition works as it does without the chat, and the chat stays.
- [ ] The layout follows the width of the window, also while it is being resized or the iPad is turned.
- [ ] A marker beside a line number opens the conversation about that line.

### What the model sees

- [ ] The model gets the question, the chosen code and the code around it. When a file is too long, it gets the part around the chosen code and the chat says so.
- [ ] A model that supports it can look up more by itself: open a definition, search names, read a file. The chat lists every file it read.
- [ ] Lookups read only the open project and the library code the app can show for it. They cannot change anything, search the web or reach another repository. One question allows about ten.
- [ ] A model cannot look up files that hold secrets, such as `.env`. Before one goes to a provider, the reader is warned, once in a conversation for each provider that receives it. The warning names every such file.
- [ ] Models without lookups, and Apple's on-device model, answer from what they were given, and the chat says so.
- [ ] Nothing in an answer loads from the web by itself, images included.

### Permission

```mermaid
flowchart TB
    Ask["Ask a question"] --> Off{"AI off for<br/>this repository?"}
    Off -->|Yes| Stop["Nothing is sent"]
    Off -->|No| Where{"Which model?"}
    Where -->|Apple on-device| Local["Answer, code stays on the iPad"]
    Where -->|Provider or own server| First{"Permission given<br/>for this one?"}
    First -->|Yes| Send["Send"]
    First -->|Not yet| Consent["Show who gets the code<br/>and what is sent"]
    Consent -->|Allow| Send
    Consent -->|Cancel| Stop
```

*Permission belongs to a provider, and each repository has its own off switch.*

- [ ] The first question to each provider or server asks for permission, naming who receives the code and what is sent. It says that the file around the chosen code usually goes along, not only the line.
- [ ] Moving a conversation from the on-device model to a provider asks first, because the earlier messages go along.
- [ ] Library code can be asked about in the form the app shows it: original source, decompiled code or signatures.

### Conversations

- [ ] With history on, conversations are kept on the iPad with their repository or folder and are there after a restart. The chat panel lists them. One or all can be deleted, and removing a repository deletes its conversations.
- [ ] After a pull or a branch switch, a marker follows its code to a new line. When the code was edited or is gone, the marker disappears, and the conversation stays in the list, says that the code has changed and shows the original code.
- [ ] With history off, a conversation lasts until it is closed and nothing is written. Turning history off while conversations are saved asks whether to keep or delete them.
- [ ] Every answer names the model that wrote it, and shows its size in tokens when the provider reports it.

### Release

```mermaid
flowchart LR
    Stack["Stack of PRs"] -->|Merged as accepted| Feature["feature/ask-a-model"]
    Feature -->|"When all of it is accepted"| Main["main"]
    Main --> T["TestFlight 1.0, build 16 and up"]
    T --> Store["App Store 1.0"]
```

*The feature reaches `main` before the first release, and everything after that comes from `main`.*

- [ ] `feature/ask-a-model` is merged into `main` once the code and its documentation are accepted. There is no separate 1.1 line any more.
- [ ] Builds use version 1.0 and go on counting from 15. An iPad that has 1.1.0 needs the first 1.0 build installed by hand, and keeps its repositories, downloads and settings.
- [ ] The privacy policy says what the AI features send, to whom, when, and that they are off until turned on. It no longer says that code is never sent.
- [ ] The App Store text and the notes for App Review mention the AI features, and the notes say how to try them without a key, with Apple's model.
- [ ] The engineer reviews the App Privacy answers for this feature and submits the app.

### Verification

- [ ] The engineer tries the on-device model on real code in a TestFlight build, on an iPad with Apple Intelligence, and decides whether it is offered, limited or dropped. It does not run on the development Mac or its simulators. Until then, what was verified without it is reported as such.
- [ ] The engineer also tries dictating a question, and one real key from OpenAI or Anthropic.
- [ ] Verify through the running app in an iPad simulator, against Ollama on the Mac: with `qwen3.5:4b`, which supports lookups, and `gemma3:4b`, which does not. Models are unloaded from Ollama after use. Cover a line, a selection and a file, both orientations, Split View, a narrow window, a pull that moves and one that changes the code, history on and off, and AI off.
- [ ] Verify follow-ups with Ollama's default context of 4096 tokens: after a question with lookups, "Say your second point again in simpler words" gets an answer that builds on the last one.
- [ ] Verify that turning AI off during an answer sends nothing more.
- [ ] Confirm that nothing is sent while AI is off, before permission is given, or for a repository with AI turned off.

## Arrival decisions

### D1. The reader brings the model, with a key
Why: the app is free and has no backend, so the reader pays their provider directly and can use any model they like.
Not taken: signing in with a Claude subscription, because Anthropic does not permit it in other developers' apps. The Claude Agent SDK, because it runs Claude Code as a separate process, which iPadOS does not allow. The developer paying for everyone, through a backend or App Attest, because the cost has no limit in a free app.

### D2. Two API formats, plus Apple's on-device model
Why: many providers and local servers accept the OpenAI format, so most need only an address. Anthropic's own API is its better-supported route.
Not taken: the OpenAI format alone, because Claude would go through a compatibility layer. An integration for each provider, because it needs an app update for every new one. Apple's cloud model, because the engineer limited Apple's models to on-device.

### D3. Off until the reader turns it on
Why: people who want only a code reader should see no AI, and no code should leave the iPad by surprise.
Not taken: Apple's model on by default with no setup, because it would put AI in front of people who did not ask for it.

### D4. The app calls the model, without MCP
Why: the questions start in the app, and the lookups it offers can stay inside it.
Not taken: an MCP server on the iPad, because it serves outside AI apps and iPadOS suspends the app soon after the reader leaves it.

### D5. The chat is a side panel on the right
Why: it is in the same place in every layout, next to the code and without hiding a file. When the code gets too narrow, the panel can be hidden.
Not taken: the first version of this decision, where the chat went beside the code, below it in portrait and over the other file in Split View, because it kept changing places and hid a file. Changed on 2026-12-27. The left sidebar taking turns between files and chat, because files could not be browsed during a chat and the column is narrow for answers. A chat inline under the line, because long answers push the code apart. A floating window, because it covers the code in question.

### D6. Ask from a line, a selection or a file
Why: a method can be asked about from the line where it starts, since the model also gets the code around it.
Not taken: a separate action for exactly one method, because the app does not know where methods end in every language. It can come later.

### D7. The model can look up code in the project
Why: explaining a call usually needs the code behind it, and without it a model guesses from the name.
Not taken: only the chosen code, because it is weak on questions across files. Approving every lookup, because one question could mean several interruptions.

### D8. Conversations are saved, with a switch
Why: questions become notes on the code, and iPadOS closes apps in the background without warning. The switch is for people who want nothing kept.
Not taken: keeping them only until the app closes, because switching apps could lose them.

### D9. Permission once per provider
Why: what matters is who receives the code. The switch for each repository covers code that must not be shared.
Not taken: once per repository, because it comes back with every new one. Every question, because people stop reading it.

### D10. Tokens without prices
Why: prices change, and the app cannot know them for a custom server.
Not taken: showing cost, for that reason. A spending limit in the app, because the provider can enforce one properly.

### D11. Part of the first release
Why: the engineer tried it in TestFlight and wants it in the launch. One version line is also simpler to keep up.
Not taken: a later release from a branch of its own, with 1.0 for `main` and 1.1 for the feature, which was the plan until 2026-12-27. Merging it switched off, because Apple does not allow hidden features.

### D12. The on-device model is judged in TestFlight
Why: Apple's model is not available on the development Mac, and the engineer's iPad has it.
Not taken: a throwaway comparison of models before building it in (the first version of this decision), because it could not include Apple's model. Changed on 2026-12-27.

### D13. Another place joins the chat when the reader says so
Why: many questions are about how two pieces of code work together, and only the reader knows whether a new place belongs to the last question.
Not taken: always starting a new chat, because each chat would be about one place only. Always adding, because unrelated questions would pile up in one chat and make each request larger.

### D14. Old lookups are left out before answers
Why: they are most of what a long conversation holds, and the model can look the code up again. Without its own last answer it cannot follow up at all.
Not taken: leaving out whole exchanges from the oldest on, because a small model then lost its last answer, or had no room left to answer. Changed on 2026-12-27.

## Settles

- ADR: source code leaves the iPad only when the person asks a question and has agreed to who receives it.
