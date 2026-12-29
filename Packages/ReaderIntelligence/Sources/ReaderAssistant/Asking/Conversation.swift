import Foundation

/// What a question is about: a file, some of its lines, or a piece of text in them.
public struct CodeSubject: Codable, Hashable, Sendable {
    /// Relative to the workspace. For library code, the library with its version and the name of the file.
    public let path: String
    /// Where library code comes from and in what form it is shown, such as `Decompiled · Newtonsoft.Json 13.0.3`.
    public let origin: String?
    /// The lines in question, or `nil` for the whole file.
    public let anchor: CodeAnchor?
    /// The selected text, when it is not simply whole lines.
    public let selection: String?

    public init(path: String, origin: String? = nil, anchor: CodeAnchor? = nil, selection: String? = nil) {
        self.path = path
        self.origin = origin
        self.anchor = anchor
        self.selection = selection
    }

    public var fileName: String { (path as NSString).lastPathComponent }

    /// Such as `Lexer.cs · line 42`.
    public var title: String { title(at: anchor?.lines) }

    /// The title once the code has moved to other lines.
    public func title(at lines: ClosedRange<Int>?) -> String {
        guard let lines else { return fileName }
        return lines.count == 1 ? "\(fileName) · line \(lines.lowerBound)"
            : "\(fileName) · lines \(lines.lowerBound)–\(lines.upperBound)"
    }
}

/// Code that goes along with a question, as it was when the person chose it. It holds as much as the largest model gets,
/// and each request takes what fits its own model.
public struct CodePlace: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let subject: CodeSubject
    public let code: CodeExcerpt

    public init(_ subject: CodeSubject, source: String) {
        id = UUID()
        self.subject = subject
        code = CodeExcerpt(of: source, around: subject.focus, characterLimit: ContextBudget.mostCode)
    }
}

extension CodeSubject {
    /// The lines that matter most. A question about a file starts at its top.
    var focus: ClosedRange<Int> { anchor?.lines ?? 1...Int.max }
}

/// A question and what came of it.
public struct Exchange: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let question: String
    /// The question for the model, without the code in `code`.
    public let prompt: ModelMessage
    /// The code that joined the conversation with this question.
    public let code: [CodePlace]?
    /// Everything that followed, lookups included.
    public var replies: [ModelMessage] = []
    public var answer = ""
    /// The model that answered, as the person knows it.
    public var model: String
    /// Whether code left the iPad for this answer.
    public var wasSent: Bool
    /// The address of the provider it was sent to. Answers from before this was kept do not have it.
    public let recipient: URL?
    /// The files the model looked up, in order.
    public var files: [String] = []
    public var notes: [Note] = []
    public var usage: TokenUsage?
    public var failure: String?

    /// What the person should know about an answer.
    public enum Note: String, Codable, Sendable {
        /// Only part of the file was sent.
        case partOfFile
        /// The model answered from what it was given, because it cannot look anything up.
        case withoutLookups
        case lookupLimit
        case earlierMessagesLeftOut
        case cutOff
        case declined
        case stopped
    }

    public init(
        _ question: String, about code: [CodePlace] = [], model: String, wasSent: Bool, to recipient: URL? = nil, date: Date = .now
    ) {
        id = UUID()
        self.date = date
        self.question = question
        prompt = .user(question)
        self.code = code.isEmpty ? nil : code
        self.model = model
        self.wasSent = wasSent
        self.recipient = recipient
    }

    /// The same question once more, with the code it had.
    public init(again exchange: Exchange, model: String, wasSent: Bool, to recipient: URL? = nil, date: Date = .now) {
        id = UUID()
        self.date = date
        question = exchange.question
        prompt = exchange.prompt
        code = exchange.code
        self.model = model
        self.wasSent = wasSent
        self.recipient = recipient
    }

    public var places: [CodePlace] { code ?? [] }

    mutating func add(_ note: Note) {
        if !notes.contains(note) { notes.append(note) }
    }
}

/// Questions and answers about one place in the code.
public struct Conversation: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let subject: CodeSubject
    public var exchanges: [Exchange] = []

    public init(subject: CodeSubject) {
        id = UUID()
        self.subject = subject
    }

    /// Everything it is about, in the order it was added.
    public var subjects: [CodeSubject] {
        exchanges.flatMap(\.places).map(\.subject).reduce(into: [subject]) { if !$0.contains($1) { $0.append($1) } }
    }
    public var lastDate: Date { exchanges.last?.date ?? .distantPast }
    /// The latest questions, if they were answered on the iPad itself.
    public var exchangesStillOnDevice: [Exchange] { exchanges(afterLast: \.wasSent) }

    /// The questions that a provider has not received yet, with their code.
    public func exchanges(notSentTo recipient: URL) -> [Exchange] { exchanges(afterLast: { $0.recipient == recipient }) }

    /// Each request takes everything before it along, so only what came after the last one has not gone the same way.
    private func exchanges(afterLast wasSent: (Exchange) -> Bool) -> [Exchange] {
        Array(exchanges.suffix(from: (exchanges.lastIndex(where: wasSent) ?? -1) + 1))
    }
}
