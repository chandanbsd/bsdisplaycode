import SwiftUI
import ReaderIntelligence

/// Where Elixir applications start, and the Mix projects with what they depend on.
struct ElixirProjectSection: View {
    let session: WorkspaceSession

    private var summary: ElixirProjectSummary { session.overview.elixir }

    var body: some View {
        if !summary.isEmpty {
            Section("Elixir") {
                ForEach(summary.entryPoints) { EntryPointButton(target: $0) }
                ForEach(summary.projects, content: project)
                if summary.projects.contains(where: { !$0.dependencies.isEmpty }) {
                    DependencyDownloadButton(session: session, language: .elixir)
                }
                ForEach(summary.lockFiles) { file in
                    ManifestButton(path: file.path, detail: "\(file.count) packages", systemImage: "lock")
                }
            }
        }
    }

    private func project(_ project: MixProject) -> some View {
        DisclosureGroup {
            ManifestButton(path: project.id, title: project.id, systemImage: "doc.text")
            ForEach(project.dependencies) { dependency in
                SidebarLabel(dependency.name, detail: description(of: dependency, in: project), systemImage: "cube")
            }
        } label: {
            SidebarLabel(project.name, detail: description(of: project), systemImage: "shippingbox")
        }
    }

    private func description(of project: MixProject) -> String {
        [project.version, project.elixir.map { "Elixir \($0)" }, project.appsPath.map { "umbrella of \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func description(of dependency: MixDependency, in project: MixProject) -> String {
        let version = switch dependency.source {
        case .umbrella, .path: "in this workspace"
        case .git: "from Git"
        case .hex: summary.version(of: dependency, in: project) ?? dependency.requirement.map { "\($0), not pinned" } ?? "not pinned"
        }
        return ([version] + dependency.environments).joined(separator: " · ")
    }
}
