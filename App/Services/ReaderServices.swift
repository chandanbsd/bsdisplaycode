import Foundation
import ReaderAssistant
import ReaderIntelligence

/// What every window shares. One library and one set of downloads serve them all, so two windows never write the
/// same files at once.
@MainActor
final class ReaderServices {
    let library = RepositoryLibrary()
    let csharp = CSharpAnalyzer()
    let rules = FrameworkRuleStore(directory: StorageDirectory.frameworkRules.url)
    let libraries: LibrarySources
    let assistant = AssistantSettings()
    let conversations = ConversationStore(directory: StorageDirectory.conversations.url)
    let chatTransport = NetworkTransport()

    init() {
        let transport = HTTPSSourceTransport()
        libraries = LibrarySources(
            java: JavaSourceStore(directory: StorageDirectory.javaSources.url, transport: transport),
            python: PythonSourceStore(directory: StorageDirectory.pythonSources.url, transport: transport),
            swift: SwiftSourceStore(directory: StorageDirectory.swiftSources.url, transport: transport),
            rust: RustSourceStore(directory: StorageDirectory.rustSources.url, transport: transport),
            go: GoSourceStore(directory: StorageDirectory.goSources.url, transport: transport),
            elixir: ElixirSourceStore(directory: StorageDirectory.elixirSources.url, transport: transport)
        )
        // A folder that cannot be made now is reported by the download or save that needs it.
        for directory in [
            StorageDirectory.javaSources, .pythonSources, .swiftSources, .rustSources, .goSources, .elixirSources,
            .frameworkRules, .conversations, .indexes,
        ] { _ = try? directory.create() }
        // Builds up to 10 kept indexes here, where nothing would ever delete them.
        try? FileManager.default.removeItem(at: .applicationSupportDirectory.appending(path: "Indexes"))
    }

    func intelligence(for workspace: SourceWorkspace) -> WorkspaceIntelligence {
        WorkspaceIntelligence(
            contents: workspace, rules: rules, libraries: libraries, indexDirectory: StorageDirectory.indexes.url
        )
    }
}
