import Foundation
import ReaderIntelligence

/// Whether compiled libraries may be shown as decompiled code. The person decides twice: with a switch for the whole
/// app, and with an answer to a waiver for each repository or folder. The native library adds its own limits, such as
/// a package's license.
enum DecompilingPermission: Int32 {
    // The values are the ones `reader_resolve` takes.
    case never = 0
    case allowed = 1
    case ask = 2

    static let settingKey = "decompileExternalCode"
    private static let answersKey = "decompilingAnswers"

    static func current(for workspace: SourceWorkspace) -> DecompilingPermission {
        let isOn = UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
        guard isOn else { return .never }
        return switch answer(for: workspace.identity) {
        case true: .allowed
        case false: .never
        case nil: .ask
        }
    }

    // MARK: - Answers

    /// The answer to the waiver, or `nil` while it has not been shown.
    static func answer(for workspace: WorkspaceIdentity) -> Bool? {
        answers[workspace.key]
    }

    static func setAnswer(_ answer: Bool?, for workspace: WorkspaceIdentity) {
        var answers = answers
        answers[workspace.key] = answer
        UserDefaults.standard.set(answers, forKey: answersKey)
    }

    private static var answers: [String: Bool] {
        UserDefaults.standard.dictionary(forKey: answersKey) as? [String: Bool] ?? [:]
    }
}
