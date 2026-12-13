import Foundation

// Decompiled code is shown only when the person has agreed: a switch for the whole app, and an answer to the
// waiver for each repository or folder. The native side adds its own limits, such as a package's license.
enum Decompiling {
    static let settingKey = "decompileExternalCode"
    private static let answersKey = "decompilingAnswers"

    static var isOn: Bool {
        UserDefaults.standard.object(forKey: settingKey) as? Bool ?? true
    }

    // What the native side is told: 0 never, 1 allowed, 2 ask before decompiling.
    static func mode(for workspace: SourceWorkspace) -> Int32 {
        guard isOn else { return 0 }
        switch answer(for: workspace) {
        case true?: return 1
        case false?: return 0
        case nil: return 2
        }
    }

    // True once accepted, false once declined, nil while the waiver has not been shown.
    static func answer(for workspace: SourceWorkspace) -> Bool? {
        answers[workspace.decompilingKey]
    }

    static func record(_ answer: Bool?, for workspace: SourceWorkspace) {
        var answers = answers
        answers[workspace.decompilingKey] = answer
        UserDefaults.standard.set(answers, forKey: answersKey)
    }

    static func forget(_ repository: SavedRepository) {
        var answers = answers
        answers[repository.decompilingKey] = nil
        UserDefaults.standard.set(answers, forKey: answersKey)
    }

    static func waiverText(for waiver: DecompilingWaiver) -> String {
        """
        The original source for \(waiver.assembly) isn't available. Decompiling rebuilds C# from the compiled \
        library, and some licenses forbid it.

        By accepting, you confirm that you have the license or permission to decompile the libraries that \
        \(waiver.repository) uses, and that you are responsible for doing so. This app disclaims responsibility \
        for decompiling that breaks a license or a law.

        The reader never decompiles a package that doesn't declare an open-source license. You can change your \
        answer in the Decompiling menu.
        """
    }

    private static var answers: [String: Bool] {
        UserDefaults.standard.dictionary(forKey: answersKey) as? [String: Bool] ?? [:]
    }
}

// The reader needs an answer before it can show decompiled code, and remembers where the person was going.
struct DecompilingWaiver: Identifiable {
    let id = UUID()
    let repository: String
    let assembly: String
    let offset: Int
    let pane: ReadingPane
}

struct DecompilingRequest: Decodable, Sendable {
    let assembly: String
    let version: String
}

extension SavedRepository {
    var decompilingKey: String { "repository/\(id.uuidString)" }
}

extension SourceWorkspace {
    var decompilingKey: String {
        repository?.decompilingKey ?? "folder/\(root.standardizedFileURL.path)"
    }
}
