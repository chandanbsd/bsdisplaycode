#if canImport(FoundationModels)
import Foundation
import FoundationModels

/// Apple's language model, which runs on the device. It has little room, so it gets no lookups.
@available(iOS 26.0, macOS 26.0, *)
public struct OnDeviceClient: ChatModel {
    public init() {}

    // Explaining code is working on given text. The stricter default refuses more of the words that code is full of,
    // such as "kill" and "abort".
    private static var model: SystemLanguageModel {
        SystemLanguageModel(guardrails: .permissiveContentTransformations)
    }

    public var supportsLookups: Bool { false }
    public var contextTokens: Int? {
        let size = Self.model.contextSize
        return size > 0 ? size : nil
    }

    /// Why the model cannot be used here, or `nil` when it can.
    public static var unavailability: String? {
        switch model.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): "This iPad does not support Apple Intelligence."
        case .unavailable(.appleIntelligenceNotEnabled): "Turn on Apple Intelligence in the Settings app to use it."
        case .unavailable(.modelNotReady): "The model is not ready. It may still be downloading."
        case .unavailable: "It is not available at the moment."
        }
    }

    public func reply(to request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        ModelEvent.stream { send in
            let messages = request.messages.joined
            guard let question = messages.last, question.role == .user else { throw ModelError.unreadableReply }
            let session = LanguageModelSession(
                model: Self.model, transcript: Self.transcript(system: request.system, messages: messages.dropLast())
            )
            send(.thinking)
            var written = ""
            do {
                // Each part is the whole answer so far.
                for try await partial in session.streamResponse(to: question.text) {
                    let text = partial.content
                    guard text.hasPrefix(written) else { continue }
                    let more = String(text.dropFirst(written.count))
                    if !more.isEmpty { send(.text(more)) }
                    written = text
                }
            } catch {
                if error is CancellationError { throw error }
                guard let known = Self.reason(for: error) else {
                    let error = error as NSError
                    throw ModelError.onDevice("\(error.domain) \(error.code)")
                }
                guard known == .declined else { throw ModelError.tooLong }
                let parts: [ModelMessage.Part] = written.isEmpty ? [] : [.text(written)]
                return ModelReply(message: ModelMessage(role: .assistant, parts: parts), ending: .declined)
            }
            try Task.checkCancellation()
            return ModelReply(message: ModelMessage(role: .assistant, parts: [.text(written)]))
        }
    }

    static func transcript(system: String, messages: some Sequence<ModelMessage>) -> Transcript {
        func segments(_ text: String) -> [Transcript.Segment] { [.text(Transcript.TextSegment(content: text))] }
        // What other models looked up earlier would not fit, and their answers have what came of it.
        let spoken = messages.filter { !$0.text.isEmpty }
        return Transcript(entries: [.instructions(Transcript.Instructions(segments: segments(system), toolDefinitions: []))]
            + spoken.map { message in
                message.role == .user ? .prompt(Transcript.Prompt(segments: segments(message.text)))
                    : .response(Transcript.Response(assetIDs: [], segments: segments(message.text)))
            })
    }

    private enum Reason {
        case tooLong
        case declined
    }

    private static func reason(for error: any Error) -> Reason? {
        #if compiler(>=6.4)
        if #available(iOS 27.0, macOS 27.0, *), let error = error as? LanguageModelError {
            switch error {
            case .contextSizeExceeded: return .tooLong
            case .guardrailViolation, .refusal: return .declined
            default: return nil
            }
        }
        #endif
        return olderReason(for: error)
    }

    /// The errors before iPadOS 27.
    @available(iOS, deprecated: 27.0)
    @available(macOS, deprecated: 27.0)
    private static func olderReason(for error: any Error) -> Reason? {
        switch error as? LanguageModelSession.GenerationError {
        case .exceededContextWindowSize: .tooLong
        case .guardrailViolation, .refusal: .declined
        default: nil
        }
    }
}
#endif
