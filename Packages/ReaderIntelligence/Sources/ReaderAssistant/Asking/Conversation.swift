import Foundation

/// What a question is about: a file, some of its lines, or a piece of text in them.
public struct CodeSubject: Codable, Hashable, Sendable {
    /// Relative to the workspace, or absolute for library code.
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

/// A question and what came of it.
public struct Exchange: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let question: String
    /// The question as it was sent, with code around it when it opened the conversation.
    public let prompt: ModelMessage
    /// Everything that followed, lookups included.
    public var replies: [ModelMessage] = []
    public var answer = ""
    /// The model that answered, as the person knows it.
    public var model: String
    /// Whether code left the iPad for this answer.
    public var wasSent: Bool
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

    public init(question: String, prompt: ModelMessage, model: String, wasSent: Bool, date: Date = .now) {
        id = UUID()
        self.date = date
        self.question = question
        self.prompt = prompt
        self.model = model
        self.wasSent = wasSent
    }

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

    public var messages: [ModelMessage] { exchanges.flatMap { [$0.prompt] + $0.replies } }
    public var lastDate: Date { exchanges.last?.date ?? .distantPast }
    /// Whether every answer so far came from the iPad itself.
    public var hasStayedOnDevice: Bool { !exchanges.contains(where: \.wasSent) }
}
