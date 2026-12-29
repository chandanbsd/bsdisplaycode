import Foundation
import Observation
import ReaderAssistant
import ReaderIntelligence

/// The conversations about one open workspace, and the one in the chat panel.
@Observable @MainActor
final class AssistantSession {
    struct Question {
        let text: String
        /// Whether it comes from the field, which is empty once it was sent.
        var isTyped = false
        /// The exchange it takes the place of, when it is asked again.
        var again: Exchange?
    }

    /// What to agree to before a question is sent, all at once: an alert cannot follow right after another one.
    struct Confirmation: Identifiable {
        enum Reason {
            case recipient(ModelProvider)
            case secrets(files: [String], ModelProvider)
            /// Some of the conversation was only on the iPad so far, and would now leave it.
            case leavingDevice(ModelProvider)
        }

        let id = UUID()
        let reasons: [Reason]
        let question: Question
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
    private var codeStates: [CodeSubject: CodeState] = [:]
    /// The code that goes along with the next question: all of it for the first one, and what was added for others.
    private(set) var added: [CodePlace] = []
    /// A place that may join the open conversation or start a new one, for the person to choose.
    var choice: CodePlace?
    /// The answer that is being written. It is apart from its conversation, so that only the chat is drawn again for
    /// each word, and not the code with its markers.
    private(set) var live: Exchange?
    private(set) var isThinking = false
    var confirmation: Confirmation?
    /// What is being typed. It is here because the panel can be hidden meanwhile.
    var draft = ""
    /// How many typed questions were sent. Each one gets a new field, see `ChatPanel`.
    private(set) var sentCount = 0

    /// The files as they were when they were asked about, by their path. Library files are found only here.
    @ObservationIgnored private var opened: [String: (file: SourceFile, source: String)] = [:]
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
        guard let subjects = current?.subjects, let first = subjects.first else { return "" }
        return title(of: first) + (subjects.count > 1 ? " + \(subjects.count - 1)" : "")
    }

    /// The title of a place, with the lines it is at now.
    func title(of subject: CodeSubject) -> String {
        if case .present(let lines) = codeState(of: subject) { subject.title(at: lines) } else { subject.title }
    }

    func codeState(of subject: CodeSubject) -> CodeState { codeStates[subject] ?? .unknown }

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
        added = previous.added
        isShown = previous.isShown
        draft = previous.draft
        findCode()
    }

    /// Opens the conversation about a line, starts one, or lets the person choose whether the place joins the open one.
    func ask(about lines: ClosedRange<Int>?, selection: String?, in page: ReadingPage) {
        opened[page.file.subjectPath] = (page.file, page.source)
        if selection == nil, let lines, let id = markers(in: page)[lines.lowerBound] {
            open(id)
            return
        }
        let subject = CodeSubject(
            path: page.file.subjectPath, origin: page.file.external?.title,
            anchor: lines.map { CodeAnchor(lines: $0, in: page.source) }, selection: selection
        )
        isShown = true
        guard let current else { return start(about: CodePlace(subject, source: page.source)) }
        guard !(current.subjects + added.map(\.subject)).contains(subject) else { return }
        let place = CodePlace(subject, source: page.source)
        if current.exchanges.isEmpty { start(about: place) } else { choice = place }
    }

    /// Starts a conversation, which is kept once something is asked.
    func start(about place: CodePlace) {
        stop()
        discardIfNotKept()
        current = Conversation(subject: place.subject)
        added = [place]
        isShown = true
        findCode()
    }

    func add(_ place: CodePlace) {
        added.append(place)
        findCode()
    }

    func remove(_ place: CodePlace) { added.removeAll { $0.id == place.id } }

    func open(_ id: Conversation.ID) {
        if current?.id != id {
            stop()
            discardIfNotKept()
            current = conversations.first { $0.id == id }
            added = []
        }
        isShown = true
        findCode()
    }

    /// Starts again about the same code, as it is now if it is still there.
    func startOver() {
        guard let current else { return }
        let subject = current.subject
        if let file = file(of: subject), let source = source(of: file) {
            let lines = subject.anchor.map { $0.locate(in: source) }
            if lines != .some(nil) {
                return start(about: CodePlace(CodeSubject(
                    path: subject.path, origin: subject.origin, anchor: lines?.map { CodeAnchor(lines: $0, in: source) },
                    selection: subject.selection
                ), source: source))
            }
        }
        if let place = current.exchanges.first?.places.first { start(about: place) }
    }

    /// Makes room for the code. The conversation, what is typed and an answer that is being written stay.
    func hide() { isShown = false }
    func show() { isShown = true }

    func close() {
        stop()
        discardIfNotKept()
        isShown = false
        current = nil
        added = []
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
            for subject in conversation.subjects where subject.path == path {
                if let lines = subject.anchor?.locate(in: page.source) { markers[lines.lowerBound] = conversation.id }
            }
        }
    }

    /// The lines of a page that the open conversation is about, in the order they were added.
    func linesInQuestion(in page: ReadingPage) -> [ClosedRange<Int>] {
        guard isVisible, let current else { return [] }
        return (current.subjects + added.map(\.subject)).reduce(into: []) { lines, subject in
            guard subject.path == page.file.subjectPath, let place = subject.anchor?.locate(in: page.source),
                  !lines.contains(place) else { return }
            lines.append(place)
        }
    }

    /// The file of a place, while the workspace has it.
    func file(of subject: CodeSubject) -> SourceFile? { workspace.file(at: subject.path) ?? opened[subject.path]?.file }

    private func source(of file: SourceFile) -> String? {
        if let opened = opened[file.subjectPath], opened.file == file { opened.source } else { try? workspace.text(of: file) }
    }

    private func findCode() {
        guard let current else { return }
        for subject in current.subjects + added.map(\.subject) {
            guard let anchor = subject.anchor else { continue }
            guard let file = file(of: subject) else {
                codeStates[subject] = subject.origin == nil ? .changed : .unknown
                continue
            }
            Task { [workspace] in
                let lines = await Task.detached { (try? workspace.text(of: file)).flatMap(anchor.locate) }.value
                codeStates[subject] = lines.map { .present($0) } ?? .changed
            }
        }
    }

    // MARK: - Asking

    /// How much of its file each place that was added brings along to the chosen model.
    var sizesOfAdded: [CodePlace.ID: ContextBudget.Shown] {
        let budget = ContextBudget(contextTokens: settings.choice.flatMap(settings.contextTokens))
        return budget.show((current?.exchanges.flatMap(\.places) ?? []) + added)
    }

    /// Asks what was typed.
    func askDraft() { ask(Question(text: draft, isTyped: true)) }

    /// Asks the last question once more, in place of an answer that failed or was stopped.
    func askAgain() {
        guard let last = current?.exchanges.last else { return }
        ask(Question(text: last.question, again: last))
    }

    /// Asks the chosen model, once the person agreed to everything that needs it.
    func ask(_ question: Question, isConfirmed: Bool = false) {
        guard !question.text.allSatisfy(\.isWhitespace), !isAnswering, isAvailable, let current, let choice = settings.choice else { return }
        guard case .provider(let id, let model) = choice else {
            // Nothing leaves the iPad, so there is nothing to agree to.
            if #available(iOS 26, *) { run(question, with: OnDeviceClient(), model: OnDeviceModel.name, choice: choice) }
            return
        }
        guard let provider = settings.provider(id) else { return }
        // Earlier code goes along too, and agreeing to send a secret to one provider does not cover the next one. A
        // question that is asked again is still in the conversation, with its code.
        let places = current.exchanges(notSentTo: provider.address).flatMap(\.places) + (question.again == nil ? added : [])
        let secrets = places.map(\.subject.path).filter(SecretFiles.contains).reduce(into: [String]()) { files, file in
            if !files.contains(file) { files.append(file) }
        }
        var reasons: [Confirmation.Reason] = []
        if !secrets.isEmpty { reasons.append(.secrets(files: secrets, provider)) }
        if !provider.isApproved {
            // It names who gets the code, which covers the earlier messages too.
            reasons.append(.recipient(provider))
        } else if !current.exchangesStillOnDevice.isEmpty {
            reasons.append(.leavingDevice(provider))
        }
        guard reasons.isEmpty || (isConfirmed && provider.isApproved) else {
            confirmation = Confirmation(reasons: reasons, question: question)
            return
        }
        let client = provider.client(for: model, key: settings.key(for: provider.id), transport: services.chatTransport)
        run(question, with: client, model: "\(model) · \(provider.name)", choice: choice, provider: provider)
    }

    /// Goes on with a question after the person agreed.
    func accept(_ confirmation: Confirmation) {
        for case .recipient(let provider) in confirmation.reasons { settings.approve(provider.id) }
        ask(confirmation.question, isConfirmed: true)
    }

    /// Asks a model. `provider` is who gets the code, or `nil` when it stays on the iPad.
    private func run(
        _ question: Question, with client: any ChatModel, model: String, choice: ModelChoice, provider: ModelProvider? = nil
    ) {
        guard var conversation = current else { return }
        var exchange: Exchange
        if let again = question.again {
            conversation.exchanges.removeAll { $0.id == again.id }
            exchange = Exchange(again: again, model: model, wasSent: provider != nil, to: provider?.address)
        } else {
            let text = question.text.trimmingCharacters(in: .whitespacesAndNewlines)
            exchange = Exchange(text, about: added, model: model, wasSent: provider != nil, to: provider?.address)
            added = []
        }
        conversation.exchanges.append(exchange)
        let shown = ContextBudget(contextTokens: client.contextTokens).show(conversation.exchanges.flatMap(\.places))
        if exchange.places.contains(where: { if case .code(let code)? = shown[$0.id] { !code.isWhole } else { false } }) {
            exchange.notes = [.partOfFile]
            conversation.exchanges[conversation.exchanges.count - 1] = exchange
        }
        if question.isTyped {
            draft = ""
            sentCount += 1
        }
        // Names are looked up from the file that joined last. Without a file there is nowhere to start from.
        let lookups = conversation.subjects.last.flatMap(file).flatMap { file in
            source(of: file).map {
                ProjectLookups(workspace: workspace, intelligence: intelligence, csharp: services.csharp, file: file, source: $0)
            }
        }
        start(conversation, with: client, lookups: lookups, choice: choice, provider: provider)
    }

    private func start(
        _ conversation: Conversation, with client: any ChatModel, lookups: ProjectLookups?, choice: ModelChoice, provider: ModelProvider?
    ) {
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
            if lookups != nil, exchange.notes.contains(.withoutLookups) { settings.setCannotSearch(choice) }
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
