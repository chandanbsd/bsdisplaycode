import SwiftUI
import ReaderIntelligence

/// Python projects with their entry points and dependencies, and requirements files.
struct PythonProjectSection: View {
    let session: WorkspaceSession
    @Environment(ReaderModel.self) private var model

    private var summary: PythonProjectSummary { session.overview.python }

    var body: some View {
        if !summary.isEmpty {
            Section("Python") {
                ForEach(summary.projects) { project in
                    ManifestButton(
                        path: project.filePath, title: project.name, detail: description(of: project),
                        systemImage: "shippingbox"
                    )
                    ForEach(project.entryPoints) { entryPointButton($0, in: project) }
                    ForEach(project.mainDependencies) { dependency in
                        SidebarLabel(dependency.displayName, detail: version(of: dependency, in: project), systemImage: "cube")
                    }
                }
                if summary.projects.contains(where: { !$0.dependencies.isEmpty }) { downloadButton }
                ForEach(summary.requirementsFiles) { file in
                    ManifestButton(
                        path: file.filePath, detail: "\(file.requirements.count) requirements", systemImage: "list.bullet"
                    )
                }
            }
        }
    }

    private func description(of project: PythonProjectInfo) -> String {
        [project.manager.rawValue, project.version, project.requiresPython.map { "Python \($0)" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func version(of dependency: PythonDependency, in project: PythonProjectInfo) -> String {
        switch summary.pin(for: dependency.name, forFile: project.filePath) {
        case .pinned(let version, _): version
        case .conflicting(let versions): "conflicting: \(versions.joined(separator: ", "))"
        case .notPinned: dependency.source == nil ? "not pinned" : "direct reference"
        }
    }

    @ViewBuilder
    private func entryPointButton(_ entryPoint: PythonEntryPoint, in project: PythonProjectInfo) -> some View {
        if let manifest = session.file(at: project.filePath) {
            Button { Task { await model.open(entryPoint, in: manifest) } } label: {
                SidebarLabel(entryPoint.name, detail: entryPoint.target, systemImage: "play")
            }
            .buttonStyle(.plain)
            .disabled(!model.isIdle)
        }
    }

    private var downloadButton: some View {
        Button { session.downloadPythonDependencies() } label: {
            SidebarLabel("Download Dependency Sources", detail: downloadStatus, systemImage: "arrow.down.circle")
        }
        .buttonStyle(.plain)
        .disabled(session.pythonDownload == .running)
    }

    private var downloadStatus: String {
        switch session.pythonDownload {
        case .idle: "Pinned versions, for offline reading"
        case .running: "Downloading…"
        case .finished(let failures) where failures.isEmpty: "Downloaded"
        case .finished(let failures): "Could not download: \(failures.keys.sorted().joined(separator: ", "))"
        }
    }
}
