import SwiftUI
import ReaderIntelligence

/// Java entry points, what annotations connect, and the Maven and Gradle projects with their dependencies.
struct JavaProjectSection: View {
    let summary: JavaProjectSummary
    @Environment(ReaderModel.self) private var model

    var body: some View {
        if !summary.isEmpty {
            Section("Java") {
                ForEach(summary.entryPoints, content: targetButton)
                ForEach(summary.frameworks, id: \.self) { SidebarLabel($0, systemImage: "square.stack.3d.up") }
                if !summary.relationships.isEmpty {
                    DisclosureGroup("Endpoints, injection and mappings") {
                        ForEach(summary.relationships, content: relationship)
                    }
                }
                ForEach(summary.projects, content: project)
            }
        }
    }

    private func targetButton(_ target: NavigationTarget) -> some View {
        Button { Task { await model.open(target) } } label: { DetailRow(title: target.title, detail: target.subtitle) }
            .disabled(!model.isIdle)
    }

    private func relationship(_ relationship: JavaRelationship) -> some View {
        DisclosureGroup(relationship.label) {
            targetButton(relationship.origin)
            if !relationship.candidates.isEmpty {
                Text("Possible destinations").font(.caption)
                ForEach(relationship.candidates, content: targetButton)
            }
        }
    }

    private func project(_ project: JavaProject) -> some View {
        DisclosureGroup(project.name) {
            ManifestButton(path: project.id, title: project.id, systemImage: "doc.text")
            ForEach(project.modules, id: \.self) { SidebarLabel($0, systemImage: "shippingbox") }
            ForEach(Array(project.details.enumerated()), id: \.offset) { Text($1).font(.caption) }
            ForEach(Array(project.dependencies.enumerated()), id: \.offset) { dependency($1) }
        }
    }

    private func dependency(_ dependency: JavaDependency) -> some View {
        VStack(alignment: .leading) {
            DetailRow(
                title: dependency.module,
                detail: "\(dependency.configuration) · \(dependency.version ?? "Version unverified")"
            )
            if let release = dependency.release {
                if summary.savedReleases.contains(release) {
                    Label("Sources saved", systemImage: "checkmark")
                } else {
                    Button("Download sources from Maven Central") { Task { await model.downloadJavaSources(release) } }
                        .buttonStyle(.borderless)
                        .disabled(!model.isIdle)
                }
            } else {
                Text("Exact release unavailable").font(.caption)
            }
        }
    }
}
