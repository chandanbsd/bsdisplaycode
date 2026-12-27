# 00007 Ask a model about code
date: 2026-12-26

A reader can ask a language model about the code on screen and read the answer beside it. The model is Apple's, on the iPad, or one the reader brings: a provider they have a key for, or a server of their own. The whole feature is off until the reader turns it on, and the app stays a read-only code reader.

This is meant for a release after 1.0. It is built on its own branch, and whether it reaches `main` is still open.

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

- [ ] In source, the reader can ask about a line by tapping its number, about selected text from the selection menu, and about the whole file from the file header. Rendered Markdown and resource previews offer only the file.
- [ ] The whole left margin beside a line reacts to the tap, and VoiceOver users have an equivalent action. Tapping a name still goes to its definition.
- [ ] Before anything is sent, the chat shows what the question is about, such as `Lexer.cs · line 42`, and which model will get it. It suggests a few questions, such as **Explain this** and **What could go wrong here?**
- [ ] The answer appears as it is written, can be stopped, and can be followed by more questions.

### Where the chat appears

```mermaid
flowchart TB
    Ask["Ask about code"] --> Width{"Is the app's window wide?"}
    Width -->|No| Sheet["Sheet from the bottom,<br/>code visible above"]
    Width -->|Yes| Split{"Is Split View on?"}
    Split -->|No| Side["Panel beside the code"]
    Split -->|Yes| Cover["Takes the place of<br/>the other pane"]
```

*The file the question came from stays visible in every case.*

- [ ] In Split View the chat covers the pane the question did not come from, in landscape and in portrait. Closing the chat brings that file back at its reading position with its Back history.
- [ ] Following a definition while the chat covers a pane hides the chat and shows the definition there.
- [ ] The layout follows the width of the window, also while it is being resized. The sheet can be made taller or shorter.
- [ ] A marker beside a line number opens the conversation about that line.

### What the model sees

- [ ] The model gets the question, the chosen code and the code around it. When a file is too long, it gets the part around the chosen code and the chat says so.
- [ ] A model that supports it can look up more by itself: open a definition, search names, read a file. The chat lists every file it read.
- [ ] Lookups read only the open project and the library code the app can show for it. They cannot change anything, search the web or reach another repository. One question allows about ten.
- [ ] A model cannot look up files that hold secrets, such as `.env`. A reader who asks about such a file is warned first.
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

- [ ] The first question to each provider or server asks for permission, naming who receives the code and what is sent.
- [ ] Moving a conversation from the on-device model to a provider asks first, because the earlier messages go along.
- [ ] Library code can be asked about in the form the app shows it: original source, decompiled code or signatures.

### Conversations

- [ ] With history on, conversations are kept on the iPad with their repository or folder and are there after a restart. The chat panel lists them. One or all can be deleted, and removing a repository deletes its conversations.
- [ ] After a pull or a branch switch, a marker follows its code to a new line. When the code was edited or is gone, the marker disappears, and the conversation stays in the list, says that the code has changed and shows the original code.
- [ ] With history off, a conversation lasts until it is closed and nothing is written. Turning history off while conversations are saved asks whether to keep or delete them.
- [ ] Every answer names the model that wrote it, and shows its size in tokens when the provider reports it.

### Branch and releases

```mermaid
flowchart LR
    Main["main"] -->|"1.0 fixes"| T1["TestFlight 1.0"]
    Main -->|"Cut here, then main<br/>merged in regularly"| Feature["feature/ask-a-model"]
    Stack["Stack of PRs"] -->|Merged as accepted| Feature
    Feature --> T2["TestFlight 1.1"]
    Feature -.->|"Only if decided, after 1.0"| Main
```

*Fixes flow from `main` to the feature branch. Nothing flows back until it is decided.*

- [ ] `feature/ask-a-model` is cut from `main`, and the PRs of this work target it, not `main`.
- [ ] A TestFlight build can be made from either branch at any time. Both belong to the same app: `main` uses version 1.0 and the feature branch 1.1, with build numbers from one shared sequence.
- [ ] Testers get the 1.1 builds through a TestFlight group of their own, so that people testing 1.0 do not receive them.
- [ ] An iPad can go from a 1.1 build back to a 1.0 build and keep its repositories, downloads and settings.
- [ ] Before the feature is released on the App Store, the privacy policy and the App Privacy answers are reviewed for it.

### Verification

- [ ] The engineer tries the on-device model on real code in a TestFlight build, on an iPad with Apple Intelligence, and decides whether it is offered, limited or dropped. It does not run on the development Mac or its simulators. Until then, what was verified without it is reported as such.
- [ ] Verify through the running app in an iPad simulator, against Ollama on the Mac: with `qwen3.5:4b`, which supports lookups, and `gemma3:4b`, which does not. Models are unloaded from Ollama after use. Cover a line, a selection and a file, both orientations, Split View, a narrow window, a pull that moves and one that changes the code, history on and off, and AI off.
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

### D5. The chat is a side panel tied to a line
Why: the code stays in place and visible, there is room for long answers, and the marker keeps the conversation attached to its line.
Not taken: a chat inline under the line, because long answers push the code apart and it is cramped in Split View. A floating window, because it covers the code in question. Two files and the chat as three columns, because each would be too narrow for code.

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

### D11. Build on a feature branch, release from both
Why: `main` still gets fixes for 1.0, and the feature can be tried through TestFlight before anyone decides to merge it.
Not taken: requirements now and code after 1.0, because the feature could not be tried yet. Merging it to `main` switched off, because it adds risk to 1.0 and Apple does not allow hidden features. A second app with its own identifier, because it needs its own App Store Connect record and signing, and testers would start with an empty library.

### D12. The on-device model is judged in TestFlight
Why: Apple's model is not available on the development Mac, and the engineer's iPad has it.
Not taken: a throwaway comparison of models before building it in (the first version of this decision), because it could not include Apple's model. Changed on 2026-12-27.

## Settles

- ADR: source code leaves the iPad only when the person asks a question and has agreed to who receives it.
