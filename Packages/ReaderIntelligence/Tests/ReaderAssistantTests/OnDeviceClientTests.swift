#if canImport(FoundationModels)
import FoundationModels
import Testing
@testable import ReaderAssistant

/// The model itself is not on every Mac, so these cover only what is given to it.
@Suite struct OnDeviceClientTests {
    @Test func tellsTheModelWhatWasSaidBefore() {
        guard #available(macOS 26, iOS 26, *) else { return }
        let transcript = OnDeviceClient.transcript(system: "Be brief.", messages: [
            .user("What is this?"),
            ModelMessage(role: .assistant, parts: [.lookup(LookupCall(id: "1", name: "read_file", arguments: "{}"))]),
            ModelMessage(role: .user, parts: [.lookupResult(LookupResult(callID: "1", text: "code"))]),
            ModelMessage(role: .assistant, parts: [.text("A lexer.")]),
        ])
        let kinds = transcript.map { entry in
            switch entry {
            case .instructions: "instructions"
            case .prompt: "prompt"
            case .response: "response"
            default: "other"
            }
        }
        #expect(kinds == ["instructions", "prompt", "response"])
    }

    @Test func saysWhyItIsMissing() {
        guard #available(macOS 26, iOS 26, *) else { return }
        #expect((OnDeviceClient.unavailability == nil) == SystemLanguageModel.default.isAvailable)
    }
}
#endif
