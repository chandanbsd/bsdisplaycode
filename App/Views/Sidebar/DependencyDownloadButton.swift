import SwiftUI
import ReaderIntelligence

/// Downloads the source of what a language's projects depend on, and says how that went.
struct DependencyDownloadButton: View {
    let session: WorkspaceSession
    let language: LanguageID

    private var download: WorkspaceSession.DependencyDownload { session.dependencyDownloads[language] ?? .idle }

    var body: some View {
        Button { session.downloadDependencies(of: language) } label: {
            SidebarLabel("Download Dependency Sources", detail: status, systemImage: "arrow.down.circle")
        }
        .foregroundStyle(.primary)
        .disabled(download == .running)
    }

    private var status: String {
        switch download {
        case .idle: "Pinned versions, for offline reading"
        case .running: "Downloading…"
        case .finished(let failures) where failures.isEmpty: "Downloaded"
        case .finished(let failures): "Could not download: \(failures.keys.sorted().joined(separator: ", "))"
        }
    }
}
