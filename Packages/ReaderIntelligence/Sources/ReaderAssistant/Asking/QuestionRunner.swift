import Foundation

/// Puts one question to a model and lets it look up code until it has an answer.
public struct QuestionRunner: Sendable {
    /// Keeps a confused model from running up a bill.
    public static let maxLookups = 10

    let model: any ChatModel
    let lookups: (any CodeLookups)?

    public init(model: any ChatModel, lookups: (any CodeLookups)?) {
        self.model = model
        self.lookups = lookups
    }

    /// Answers the last exchange of a conversation, and hands over the exchange each time there is more of it. The
    /// exchange can be continued from at any moment, so a stopped or failed answer leaves the conversation usable.
    @MainActor
    public func answer(_ conversation: Conversation, update: (Exchange, _ isThinking: Bool) -> Void) async {
        guard var exchange = conversation.exchanges.last else { return }
        let budget = ContextBudget(contextTokens: model.contextTokens)
        let earlier = conversation.exchanges.dropLast()
        var tools = lookups != nil && model.supportsLookups ? LookupKind.allCases.map(\.tool) : []
        if tools.isEmpty { exchange.add(.withoutLookups) }
        var lookupCount = 0
        /// Whether the model has to answer now, from what it has.
        var isLast = false
        /// The text of the current reply, which is not part of `replies` until the reply is whole.
        var partial = ""

        do {
            while true {
                // Stopped while it was looking something up: nothing more is sent.
                try Task.checkCancellation()
                // Without room for a lookup or two, a model would look nothing up for a follow-up.
                let reserve = tools.isEmpty || isLast ? 0 : max(0, 2 * budget.lookup - ContextBudget.size(of: exchange.replies))
                let fitted = budget.messages(for: earlier + [exchange], leaving: reserve)
                if !fitted.isWhole { exchange.add(.earlierMessagesLeftOut) }
                let size = ContextBudget.size(of: fitted.messages)
                // A local server would drop the start of it, which is the code, and answer all the same.
                guard size <= budget.characters else { throw ModelError.tooLong }
                var request = ModelRequest(system: QuestionPrompt.system, messages: isLast ? fitted.messages.withoutTools : fitted.messages)
                request.tools = isLast ? [] : tools
                request.allowsLookups = lookupCount < Self.maxLookups && size + budget.lookup <= budget.request

                let written = exchange.answer
                partial = ""
                var reply: ModelReply?
                do {
                    for try await event in model.reply(to: request) {
                        switch event {
                        case .thinking: update(exchange, true)
                        case .text(let text):
                            partial += text
                            exchange.answer = Self.join(written, partial)
                            update(exchange, false)
                        case .reply(let whole): reply = whole
                        }
                    }
                } catch ModelError.lookupsUnsupported where !tools.isEmpty {
                    tools = []
                    exchange.add(.withoutLookups)
                    continue
                }
                try Task.checkCancellation()
                guard let reply else { throw ModelError.unreadableReply }

                if let usage = reply.usage { exchange.usage = exchange.usage.map { $0 + usage } ?? usage }
                partial = ""
                let calls = reply.message.lookups
                if !calls.isEmpty, reply.message.text.isEmpty, !isLast, !request.allowsLookups {
                    // Told to answer and still asking, which some servers let a model do.
                    exchange.add(.lookupLimit)
                    isLast = true
                    continue
                }
                guard !calls.isEmpty, !isLast, request.allowsLookups, let lookups else {
                    let said = reply.message.parts.filter { if case .lookup = $0 { false } else { true } }
                    if !said.isEmpty { exchange.replies.append(ModelMessage(role: .assistant, parts: said)) }
                    switch reply.ending {
                    case .complete: break
                    case .cutOff: exchange.add(.cutOff)
                    case .declined: exchange.add(.declined)
                    }
                    // However it came about, the person gets a reason.
                    if exchange.answer.isEmpty, reply.ending == .complete {
                        exchange.failure = "The model sent an empty answer. Ask again, or try another model."
                    }
                    break
                }

                var results: [ModelMessage.Part] = []
                for call in calls {
                    guard lookupCount < Self.maxLookups else {
                        exchange.add(.lookupLimit)
                        results.append(.lookupResult(LookupResult(
                            callID: call.id, text: "No more lookups are possible. Answer from what you have seen.", isError: true
                        )))
                        continue
                    }
                    lookupCount += 1
                    let answer = await LookupKind.answer(call, with: lookups, characterLimit: budget.lookup / calls.count)
                    try Task.checkCancellation()
                    for file in answer.files where !exchange.files.contains(file) { exchange.files.append(file) }
                    results.append(.lookupResult(LookupResult(callID: call.id, text: answer.text, isError: answer.isError)))
                }
                // Both at once: a lookup without its result would make the conversation unusable.
                exchange.replies += [reply.message, ModelMessage(role: .user, parts: results)]
                update(exchange, true)
            }
        } catch {
            if !partial.isEmpty { exchange.replies.append(ModelMessage(role: .assistant, parts: [.text(partial)])) }
            if error is CancellationError || (error as? URLError)?.code == .cancelled || Task.isCancelled {
                exchange.add(.stopped)
            } else {
                exchange.failure = error.localizedDescription
            }
        }
        update(exchange, false)
    }

    private static func join(_ first: String, _ second: String) -> String {
        first.isEmpty ? second : first + "\n\n" + second
    }
}
