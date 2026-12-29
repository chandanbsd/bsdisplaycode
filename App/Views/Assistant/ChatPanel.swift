import ReaderAssistant
import SwiftUI

/// The conversation about a piece of code, in a panel on the right.
struct ChatPanel: View {
    let assistant: AssistantSession
    @Environment(ReaderModel.self) private var model
    @Environment(AssistantSettings.self) private var settings
    @State private var showsConversations = false
    @State private var link: URL?
    @State private var followsAnswer = true
    @State private var keepsTyping = false
    /// The question field that has the keyboard, by its turn.
    @FocusState private var typing: Int?

    var body: some View {
        @Bindable var assistant = assistant
        VStack(spacing: 0) {
            header
            Divider()
            if let conversation = assistant.current {
                messages(conversation)
                Divider()
                entry(conversation)
            }
        }
        .background(Color(uiColor: .systemBackground))
        .alert("Ask About \(assistant.choice?.subject.title ?? "")?", item: $assistant.choice) { place in
            Button("Add to This Chat") { assistant.add(place) }
            Button("New Chat") { assistant.start(about: place) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Add it to ask how it works together with the code this chat is about.")
        }
        .alert("Send Code?", item: $assistant.confirmation) { confirmation in
            Button("Send") { assistant.accept(confirmation) }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
        // A model may write any address, with code in it, so the person sees all of it before it is opened.
        .environment(\.openURL, OpenURLAction { url in
            link = url
            return .handled
        })
        .alert("Open This Link?", item: $link) { url in
            Button("Open") { UIApplication.shared.open(url) }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.absoluteString) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Chat")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(assistant.title).font(.headline).lineLimit(1).accessibilityAddTraits(.isHeader)
                modelMenu
            }
            Spacer(minLength: 0)
            Group {
                Button("Conversations", systemImage: "list.bullet") { showsConversations = true }
                    .popover(isPresented: $showsConversations) { ConversationList(assistant: assistant) }
                Button("New Conversation", systemImage: "square.and.pencil") { assistant.startOver() }
                    .disabled(assistant.current?.exchanges.isEmpty != false)
                Button("Hide Chat", systemImage: "xmark") { assistant.hide() }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var modelMenu: some View {
        @Bindable var settings = settings
        return Menu {
            Picker("Model", selection: $settings.choice) {
                ForEach(settings.choices, id: \.self) { choice in
                    Text(settings.title(of: choice)).tag(ModelChoice?.some(choice))
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(settings.choice.map(settings.title) ?? "No Model")
                Image(systemName: "chevron.up.chevron.down").imageScale(.small)
            }
            .font(.caption)
            .lineLimit(1)
        }
        .disabled(settings.choices.isEmpty || assistant.isAnswering)
        .accessibilityLabel("Model")
        .accessibilityValue(settings.choice.map(settings.title) ?? "None")
    }

    // MARK: - Messages

    private func messages(_ conversation: Conversation) -> some View {
        ScrollViewReader { scroll in
            ScrollView { transcript(conversation).id(conversation.id) }
                .defaultScrollAnchor(.bottom, for: .initialOffset)
                .scrollDismissesKeyboard(.interactively)
                // Follows the answer while it is written, unless the person scrolls up to read. The default anchor alone
                // loses the end when the text starts out shorter than the panel.
                .onScrollPhaseChange { _, phase, context in
                    switch phase {
                    case .tracking, .interacting, .decelerating: followsAnswer = false
                    case .idle where !followsAnswer: followsAnswer = context.geometry.isAtEnd
                    default: break
                    }
                }
                .onScrollGeometryChange(for: CGSize.self) {
                    CGSize(width: $0.contentSize.height, height: $0.containerSize.height)
                } action: { _, _ in
                    if followsAnswer { scroll.scrollTo(conversation.id, anchor: .bottom) }
                }
                // A new question comes into view also from further up.
                .onChange(of: conversation.exchanges.last?.id) {
                    followsAnswer = true
                    scroll.scrollTo(conversation.id, anchor: .bottom)
                }
        }
        .id(conversation.id)
        .onChange(of: conversation.id) { followsAnswer = true }
    }

    private func transcript(_ conversation: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            PlaceView(assistant: assistant, subject: conversation.subject, place: conversation.exchanges.isEmpty ? assistant.added.first : nil)
            if settings.choices.isEmpty {
                ContentUnavailableView(
                    "No Model Yet", systemImage: "text.bubble",
                    description: Text("Add a provider in Settings to ask about this code. \(OnDeviceModel.name): \(OnDeviceModel.unavailability ?? "")")
                )
            } else if conversation.exchanges.isEmpty {
                suggestions(about: conversation.subject)
            }
            ForEach(conversation.exchanges) { exchange in
                let live = assistant.live.flatMap { $0.id == exchange.id ? $0 : nil }
                let isLast = exchange.id == conversation.exchanges.last?.id
                if exchange.id != conversation.exchanges.first?.id {
                    ForEach(exchange.places) { PlaceView(assistant: assistant, subject: $0.subject, isAdded: true) }
                }
                ExchangeView(exchange: live ?? exchange, isAnswering: live != nil, isThinking: live != nil && assistant.isThinking)
                if isLast, !assistant.isAnswering, exchange.canBeAskedAgain {
                    Button("Try Again", systemImage: "arrow.clockwise") { assistant.askAgain() }
                        .font(.footnote)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .disabled(settings.choice == nil)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
    }

    private func suggestions(about subject: CodeSubject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(questions(about: subject), id: \.self) { question in
                Button(question) { assistant.ask(.init(text: question)) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
        }
        .font(.subheadline)
    }

    private func questions(about subject: CodeSubject) -> [String] {
        var questions = if subject.selection != nil {
            ["Explain this"]
        } else if let lines = subject.anchor?.lines {
            [lines.count == 1 ? "Explain this line" : "Explain these lines", "Explain the method or type around it"]
        } else {
            ["Explain this file"]
        }
        questions.append("What could go wrong here?")
        // Without a search, a model can only guess.
        if settings.choice.map(settings.canSearch) == true { questions.append("Where is this used?") }
        return questions
    }

    // MARK: - Entry

    private func entry(_ conversation: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !conversation.exchanges.isEmpty, !assistant.added.isEmpty { AddedPlaces(assistant: assistant) }
            entryField(conversation)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func entryField(_ conversation: Conversation) -> some View {
        let turn = assistant.sentCount
        return HStack(alignment: .bottom, spacing: 10) {
            // The keyboard can write once more into a field after its text was sent, as dictation does when it finishes.
            // So each question gets a field of its own, and what the last one still says is ignored. That one stays
            // until the new one has the focus, because the keyboard would close without either.
            ZStack {
                ForEach(typing == turn - 1 ? [turn - 1, turn] : [turn], id: \.self) { field in
                    questionField(field, prompt: conversation.exchanges.isEmpty ? "Ask about this code" : "Ask a follow-up")
                        .frame(height: field == turn ? nil : 0)
                        .opacity(field == turn ? 1 : 0)
                }
            }
            .onChange(of: turn) { if keepsTyping { typing = turn } }
            if assistant.isAnswering {
                Button("Stop", systemImage: "stop.circle.fill") { assistant.stop() }
            } else {
                Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                    .disabled(assistant.draft.allSatisfy(\.isWhitespace) || settings.choice == nil)
            }
        }
        .labelStyle(.iconOnly)
        .imageScale(.large)
    }

    private func questionField(_ field: Int, prompt: String) -> some View {
        let text = Binding {
            assistant.sentCount == field ? assistant.draft : ""
        } set: {
            if assistant.sentCount == field { assistant.draft = $0 }
        }
        return TextField(prompt, text: text, axis: .vertical)
            .lineLimit(1...5)
            .accessibilityLabel("Question")
            .focused($typing, equals: field)
            .submitLabel(.send)
            .onSubmit(send)
            // Return sends, and a vertical field would take it as a line break.
            .onChange(of: text.wrappedValue) { old, new in
                if new == old + "\n" {
                    assistant.draft = old
                    send()
                }
            }
    }

    private func send() {
        keepsTyping = typing != nil
        assistant.askDraft()
    }
}

private extension ScrollGeometry {
    /// Within a line of it, since a finger rarely stops at the very end.
    var isAtEnd: Bool { visibleRect.maxY >= contentSize.height - 24 }
}

/// A place in the code that a conversation is about, and whether it is still there.
private struct PlaceView: View {
    let assistant: AssistantSession
    let subject: CodeSubject
    /// The place while it still waits for its question, to say how much of the file goes along.
    var place: CodePlace?
    /// Whether it joined later, and so is not in the title.
    var isAdded = false
    @Environment(ReaderModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isAdded { Label("Added \(assistant.title(of: subject))", systemImage: "plus.bubble").font(.footnote).foregroundStyle(.secondary) }
            if assistant.codeState(of: subject) == .changed {
                Label("This code has changed. This is how it was.", systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let code = subject.selection ?? subject.anchor?.code {
                ScrollView(.horizontal, showsIndicators: false) {
                    Text(Self.preview(of: code))
                        .font(.system(.footnote, design: .monospaced))
                        .padding(10)
                }
                .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
            }
            if let place, let size = assistant.sizesOfAdded[place.id] {
                Label(size.description, systemImage: "doc.text").font(.footnote).foregroundStyle(.secondary)
            }
            if let file = assistant.file(of: subject), !model.isOpen(file) {
                Button("Show in File", systemImage: "arrow.turn.down.right") { Task { await model.showCode(of: subject, in: assistant) } }
                    .font(.footnote)
                    .disabled(!model.isIdle)
            }
        }
    }

    /// The first lines, without the indentation they share.
    private static func preview(of code: String) -> String {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false).prefix(12)
        let indents = lines.filter { !$0.allSatisfy(\.isWhitespace) }.map { $0.prefix(while: \.isWhitespace).count }
        return lines.map { String($0.dropFirst(min(indents.min() ?? 0, $0.prefix(while: \.isWhitespace).count))) }.joined(separator: "\n")
    }
}

/// The places that join the conversation with the next question.
private struct AddedPlaces: View {
    let assistant: AssistantSession

    var body: some View {
        let sizes = assistant.sizesOfAdded
        ForEach(assistant.added) { place in
            HStack(spacing: 8) {
                Image(systemName: "plus.bubble").foregroundStyle(.tint).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(assistant.title(of: place.subject)).lineLimit(1)
                    Text(sizes[place.id]?.description ?? "").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Remove \(assistant.title(of: place.subject))", systemImage: "xmark.circle.fill") { assistant.remove(place) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private extension ContextBudget.Shown {
    /// How much of a file goes along with a question.
    var description: String {
        switch self {
        case .above: "Its code is already in this chat"
        case .code(let code) where code.isWhole: "Whole file, \(code.lineCount == 1 ? "1 line" : "\(code.lineCount) lines")"
        case .code(let code): "Lines \(code.lines.lowerBound)–\(code.lines.upperBound) of \(code.lineCount)"
        }
    }
}

private extension Exchange {
    var canBeAskedAgain: Bool { failure != nil || notes.contains(.stopped) || notes.contains(.declined) }
}

private struct ExchangeView: View {
    let exchange: Exchange
    let isAnswering: Bool
    let isThinking: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(exchange.question)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("You asked: \(exchange.question)")
            if !exchange.answer.isEmpty { AnswerText(text: exchange.answer) }
            if isAnswering, isThinking || exchange.answer.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Thinking…").foregroundStyle(.secondary)
                }
                .font(.footnote)
            }
            if let failure = exchange.failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.red)
            }
            if !isAnswering { details }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 3) {
            // Without an answer there is nothing for the notes to explain, apart from why there is none.
            ForEach(exchange.answer.isEmpty ? exchange.notes.filter(\.explainsMissingAnswer) : exchange.notes, id: \.self) {
                Text($0.text)
            }
            if !exchange.files.isEmpty { Text("Looked at \(exchange.files.formatted(.list(type: .and)))") }
            Text([exchange.model, exchange.usage.map { "\(($0.input + $0.output).formatted()) tokens" }].compactMap { $0 }.joined(separator: " · "))
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

/// The saved conversations of the open workspace.
private struct ConversationList: View {
    let assistant: AssistantSession
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(assistant.conversations) { conversation in
                    Button {
                        dismiss()
                        assistant.open(conversation.id)
                        Task { await model.showCode(of: conversation.subject, in: assistant) }
                    } label: {
                        DetailRow(
                            title: conversation.exchanges.first?.question ?? "",
                            detail: "\(conversation.subject.title) · \(conversation.lastDate.formatted(.relative(presentation: .named)))"
                        )
                        .lineLimit(2)
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { offsets in
                    let deleted = offsets.map { assistant.conversations[$0] }
                    Task {
                        do {
                            for conversation in deleted { try await assistant.delete(conversation) }
                        } catch {
                            model.errorMessage = error.localizedDescription
                        }
                    }
                }
            }
            .overlay {
                if assistant.conversations.isEmpty {
                    ContentUnavailableView("No Conversations", systemImage: "text.bubble")
                }
            }
            .navigationTitle("Conversations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { EditButton().disabled(assistant.conversations.isEmpty) }
            }
        }
        .frame(idealWidth: 380, idealHeight: 440)
    }
}

private extension Exchange.Note {
    var explainsMissingAnswer: Bool { [.stopped, .declined, .cutOff, .lookupLimit].contains(self) }

    var text: String {
        switch self {
        case .partOfFile: "The file is long, so the model got the part around this code."
        case .withoutLookups: "Answered from this file only, without looking up other code."
        case .lookupLimit: "The model reached the limit on looking up code."
        case .earlierMessagesLeftOut: "Earlier messages were left out to make room."
        case .cutOff: "The answer reached the model's length limit."
        case .declined: "The provider declined to answer. Another model may."
        case .stopped: "Stopped."
        }
    }
}

private extension AssistantSession.Confirmation {
    var message: String { reasons.map(\.message).joined(separator: "\n\n") }
}

private extension AssistantSession.Confirmation.Reason {
    var message: String {
        switch self {
        case .recipient(let provider):
            """
            Your questions will be sent to \(provider.name) at \(provider.address.host() ?? ""), with the code they are about and \
            usually the rest of its file. The model may also read other files of this project and its libraries to answer.\
            \(provider.isLocal ? "" : " The provider's own terms say what happens to them.")

            You are asked once for each provider. You can turn AI off for a repository in Settings.
            """
        case .secrets(let files, let provider):
            """
            \(files.formatted(.list(type: .and))) may hold passwords or keys. What is in \(files.count == 1 ? "it" : "them") \
            will be sent to \(provider.name) with your question.
            """
        case .leavingDevice(let provider):
            "Some of this conversation has stayed on your iPad so far. All of it will be sent to \(provider.name)."
        }
    }
}
