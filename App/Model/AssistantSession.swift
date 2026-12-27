import Foundation
import Observation
import ReaderAssistant
import ReaderIntelligence

/// The conversations about one open workspace, and the one in the chat panel.
@Observable @MainActor
final class AssistantSession {
    /// Something to agree to before a question is sent.
    struct Confirmation: Identifiable {
        enum Reason {
            case recipient(ModelProvider)
            case secrets(file: String)
            /// Answers so far came from the iPad itself, and would now leave it.
            case leavingDevice(ModelProvider)
        }

        let id = UUID()
        let reason: Reason
        let question: String
        let isTyped: Bool
    }

    /// Whether the code of a conversation is still in its file.
    enum CodeState: Equatable {
        case unknown
        case present(ClosedRange<Int>)
        case changed
    }

    private let services: ReaderServices
    private let workspace: SourceWorkspace
    private let intelligence: WorkspaceIntelligence
    private var settings: AssistantSettings { services.assistant }

    /// The conversations with at least one question, the latest first.
    private(set) var conversations: [Conversation] = []
    /// The conversation in the panel, which is a new one until something is asked.
    private(set) var current: Conversation?
    private(set) var isShown = false
    /// Whether the conversation was started from the second pane, which then stays in view.
    var isFromSecondPane = false
    private(set) var codeState = CodeState.unknown
    /// The answer that is being written. It is apart from its conversation, so that only the chat is drawn again for
    /// each word, and not the code with its markers.
    private(set) var live: Exchange?
    private(set) var isThinking = false
    var confirmation: Confirmation?
    /// What is being typed. It is here because the panel changes places with the size of the window.
    var draft = ""
    /// How many typed questions were sent. Each one gets a new field, see `ChatPanel`.
    private(set) var sentCount = 0

    /// The file as it was when the conversation was opened from it.
    @ObservationIgnored private var opened: (file: SourceFile, source: String)?
    @ObservationIgnored private var answering: Task<Void, Never>?

    init(workspace: SourceWorkspace, intelligence: WorkspaceIntelligence, services: ReaderServices) {
        self.workspace = workspace
        self.intelligence = intelligence
        self.services = services
    }

    var isAvailable: Bool { settings.isAvailable(in: workspace.identity) }
    var isVisible: Bool { isShown && isAvailable && current != nil }
    var isAnswering: Bool { live != nil }

    var title: String {
        guard let subject = current?.subject else { return "" }
        return if case .present(let lines) = codeState { subject.title(at: lines) } else { subject.title }
    }

    // MARK: - Opening and closing

    func load() async {
        let saved = await services.conversations.conversations(of: workspace.identity.key)
        savedIDs.formUnion(saved.map(\.id))
        let known = Set(conversations.map(\.id))
        conversations = (conversations + saved.filter { !known.contains($0.id) }).sorted { $0.lastDate > $1.lastDate }
    }

    /// Takes over from the session before a pull or a change of branch, so that the chat stays.
    func adopt(_ previous: AssistantSession) {
        previous.stop()
        conversations = previous.conversations
        savedIDs = previous.savedIDs
        current = previous.current
        isShown = previous.isShown
        isFromSecondPane = previous.isFromSecondPane
        draft = previous.draft
        findCode()
    }

    /// Opens the conversation about a line, or starts one.
    func ask(about lines: ClosedRange<Int>?, selection: String?, in page: ReadingPage, isFromSecondPane: Bool) {
        self.isFromSecondPane = isFromSecondPane
        opened = (page.file, page.source)
        if selection == nil, let lines, let id = markers(in: page)[lines.lowerBound] {
            open(id)
            return
        }
        stop()
        discardIfNotKept()
        current = Conversation(subject: CodeSubject(
            path: page.file.subjectPath, origin: page.file.external?.title,
            anchor: lines.map { CodeAnchor(lines: $0, in: page.source) }, selection: selection
        ))
        codeState = lines.map { .present($0) } ?? .unknown
        isShown = true
    }

    func open(_ id: Conversation.ID) {
        if current?.id != id {
            stop()
            discardIfNotKept()
            current = conversations.first { $0.id == id }
        }
        isShown = true
        findCode()
    }

    /// Starts again about the same code.
    func startOver() {
        guard let subject = current?.subject else { return }
        stop()
        discardIfNotKept()
        current = Conversation(subject: subject)
    }

    /// Makes room for something else. The marker brings the conversation back.
    func hide() { isShown = false }

    func close() {
        stop()
        discardIfNotKept()
        isShown = false
        current = nil
        draft = ""
    }

    /// Without history, a conversation ends when it is closed.
    private func discardIfNotKept() {
        guard !settings.keepsHistory, let id = current?.id, !savedIDs.contains(id) else { return }
        conversations.removeAll { $0.id == id }
    }

    /// Those that were written to the iPad, which stay when history is turned off later.
    @ObservationIgnored private var savedIDs: Set<Conversation.ID> = []

    func delete(_ conversation: Conversation) async throws {
        if current?.id == conversation.id { close() }
        conversations.removeAll { $0.id == conversation.id }
        try await services.conversations.delete(conversation.id, of: workspace.identity.key)
    }

    /// After every conversation was deleted in Settings.
    func forgetAll() {
        close()
        conversations = []
    }

    // MARK: - Markers

    /// The conversations about lines of a page, by the line their code starts at now.
    func markers(in page: ReadingPage) -> [Int: Conversation.ID] {
        guard isAvailable else { return [:] }
        let path = page.file.subjectPath
        return conversations.reversed().reduce(into: [:]) { markers, conversation in
            guard conversation.subject.path == path, let anchor = conversation.subject.anchor,
                  let lines = anchor.locate(in: page.source) else { return }
            markers[lines.lowerBound] = conversation.id
        }
    }

    /// The lines of a page that the open conversation is about.
    func linesInQuestion(in page: ReadingPage) -> ClosedRange<Int>? {
        guard isVisible, let subject = current?.subject, subject.path == page.file.subjectPath else { return nil }
        return subject.anchor?.locate(in: page.source)
    }

    /// The file the open conversation is about, while the workspace has it.
    var file: SourceFile? {
        guard let path = current?.subject.path else { return nil }
        return workspace.file(at: path) ?? (opened?.file.subjectPath == path ? opened?.file : nil)
    }

    private func findCode() {
        codeState = .unknown
        guard let id = current?.id, let anchor = current?.subject.anchor, let file else {
            if current?.subject.anchor != nil, current?.subject.origin == nil { codeState = .changed }
            return
        }
        Task { [workspace] in
            let lines = await Task.detached { (try? workspace.text(of: file)).flatMap(anchor.locate) }.value
            if current?.id == id { codeState = lines.map { .present($0) } ?? .changed }
        }
    }

    // MARK: - Asking

    /// Asks what was typed.
    func askDraft() { ask(draft, isTyped: true) }

    /// Asks the chosen model, after everything that needs an answer first has one.
    func ask(_ question: String, isTyped: Bool = false, confirmed: Set<String> = []) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isAnswering, isAvailable, let current, let choice = settings.choice else { return }
        guard case .provider(let id, let model) = choice else {
            // Nothing leaves the iPad, so there is nothing to agree to.
            if #available(iOS 26, *) {
                run(question, isTyped: isTyped, with: OnDeviceClient(), model: OnDeviceModel.name, provider: nil)
            }
            return
        }
        guard let provider = settings.provider(id) else { return }
        func confirm(_ reason: Confirmation.Reason) {
            confirmation = Confirmation(reason: reason, question: question, isTyped: isTyped)
        }
        if current.exchanges.isEmpty, SecretFiles.contains(current.subject.path), !confirmed.contains("secrets") {
            return confirm(.secrets(file: current.subject.fileName))
        }
        guard provider.isApproved else { return confirm(.recipient(provider)) }
        if !current.exchanges.isEmpty, current.hasStayedOnDevice, !confirmed.contains("leaving") {
            return confirm(.leavingDevice(provider))
        }
        let client = provider.client(for: model, key: settings.key(for: provider.id), transport: services.chatTransport)
        run(question, isTyped: isTyped, with: client, model: "\(model) · \(provider.name)", provider: provider)
    }

    /// Goes on with a question after the person agreed.
    func accept(_ confirmation: Confirmation) {
        var confirmed: Set<String> = ["secrets"]
        switch confirmation.reason {
        case .secrets: break
        case .recipient(let provider):
            settings.approve(provider.id)
            // The question named who gets the code, which covers the earlier messages too.
            confirmed.insert("leaving")
        case .leavingDevice: confirmed.insert("leaving")
        }
        ask(confirmation.question, isTyped: confirmation.isTyped, confirmed: confirmed)
    }

    /// Asks a model. `provider` is who gets the code, or `nil` when it stays on the iPad.
    private func run(_ question: String, isTyped: Bool, with client: any ChatModel, model: String, provider: ModelProvider?) {
        guard var conversation = current else { return }
        let wasSent = provider != nil
        var lookups: ProjectLookups?
        if let file {
            let source = opened.flatMap { $0.file == file ? $0.source : nil } ?? (try? workspace.text(of: file)) ?? ""
            if conversation.exchanges.isEmpty {
                let limit = ContextBudget(contextTokens: client.contextTokens).excerpt
                let (prompt, excerpt) = QuestionPrompt.opening(
                    question, about: conversation.subject, source: source, characterLimit: limit
                )
                var exchange = Exchange(question: question, prompt: prompt, model: model, wasSent: wasSent)
                if !excerpt.isWhole { exchange.notes = [.partOfFile] }
                conversation.exchanges = [exchange]
            } else {
                conversation.exchanges.append(Exchange(question: question, prompt: .user(question), model: model, wasSent: wasSent))
            }
            lookups = ProjectLookups(
                workspace: workspace, intelligence: intelligence, csharp: services.csharp, file: file, source: source
            )
        } else {
            // The file is gone, and with it what lookups would start from. The conversation still has its code.
            guard !conversation.exchanges.isEmpty else { return }
            conversation.exchanges.append(Exchange(question: question, prompt: .user(question), model: model, wasSent: wasSent))
        }
        if isTyped {
            draft = ""
            sentCount += 1
        }
        start(conversation, with: client, lookups: lookups, provider: provider)
    }

    private func start(_ conversation: Conversation, with client: any ChatModel, lookups: ProjectLookups?, provider: ModelProvider?) {
        guard var exchange = conversation.exchanges.last else { return }
        current = conversation
        conversations.removeAll { $0.id == conversation.id }
        conversations.insert(conversation, at: 0)
        live = exchange
        isThinking = true
        answering = Task {
            await QuestionRunner(model: client, lookups: lookups).answer(conversation) { latest, isThinking in
                exchange = latest
                guard live?.id == latest.id else { return }
                // An answer can take several requests, and each needs the permission that the first one had.
                guard isAllowed(provider) else { return stop() }
                live = latest
                self.isThinking = isThinking
            }
            keep(exchange, in: conversation.id)
            if live?.id == exchange.id { live = nil }
            await save(conversation.id)
        }
    }

    /// Whether code may still go to a provider: AI is on here, and the provider is there as it was agreed to.
    private func isAllowed(_ provider: ModelProvider?) -> Bool {
        guard isAvailable, let provider else { return isAvailable }
        guard let now = settings.provider(provider.id) else { return false }
        return now.isApproved && now.address == provider.address
    }

    /// Puts an answer into its conversation, which can have gone on or been deleted in the meantime.
    private func keep(_ exchange: Exchange, in id: Conversation.ID) {
        func put(in conversation: inout Conversation) {
            guard let index = conversation.exchanges.firstIndex(where: { $0.id == exchange.id }) else { return }
            conversation.exchanges[index] = exchange
        }
        if var conversation = current, conversation.id == id {
            put(in: &conversation)
            current = conversation
        }
        if let index = conversations.firstIndex(where: { $0.id == id }) { put(in: &conversations[index]) }
    }

    /// Stops the answer. What was written so far stays, and the next question can be asked at once.
    func stop() {
        answering?.cancel()
        guard var stopped = live, let id = conversations.first(where: { $0.exchanges.last?.id == stopped.id })?.id else { return }
        if !stopped.notes.contains(.stopped) { stopped.notes.append(.stopped) }
        keep(stopped, in: id)
        live = nil
    }

    private func save(_ id: Conversation.ID) async {
        guard settings.keepsHistory, let conversation = conversations.first(where: { $0.id == id }) else { return }
        savedIDs.insert(id)
        // One that cannot be saved is still there until the app closes, and the next answer tries again.
        try? await services.conversations.save(conversation, of: workspace.identity.key)
    }
}
