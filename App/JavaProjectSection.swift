import SwiftUI
import ReaderIntelligence

struct JavaProjectSection: View {
    let model: ReaderModel
    let workspace: SourceWorkspace

    private func jump(_ target: NavigationTarget) -> some View {
        Button {
            if let origin = model.mainPane?.page.location {
                Task { await model.openCandidate(target, from: origin) }
            }
        } label: {
            VStack(alignment: .leading) {
                Text(target.title)
                Text(target.subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    var body: some View {
        Section("Java") {
            ForEach(model.javaEntries) { target in jump(target) }
            ForEach(model.javaFrameworks, id: \.self) { name in Label(name, systemImage: "square.stack.3d.up") }
            if !model.javaRelationships.isEmpty {
                DisclosureGroup("Endpoints, injection and mappings") {
                    ForEach(model.javaRelationships) { link in
                        DisclosureGroup(link.label) {
                            jump(link.origin)
                            if !link.candidates.isEmpty {
                                Text("Possible destinations").font(.caption)
                                ForEach(link.candidates) { target in jump(target) }
                            }
                        }
                    }
                }
            }
            ForEach(model.javaProjects) { project in
                DisclosureGroup(project.name) {
                    if let file = workspace.files.first(where: { $0.path == project.id }) {
                        Button(project.id) { Task { await model.openFile(file) } }
                    }
                    ForEach(project.modules, id: \.self) { module in
                        Label(module, systemImage: "shippingbox")
                    }
                    ForEach(project.details, id: \.self) { Text($0).font(.caption) }
                    ForEach(Array(project.dependencies.enumerated()), id: \.offset) { _, dependency in
                        VStack(alignment: .leading) {
                            Text(dependency.module)
                            Text(dependency.configuration + " · " + (dependency.version ?? "Version unverified"))
                                .font(.caption).foregroundStyle(.secondary)
                            if dependency.sourceURL != nil {
                                if model.javaFiles.values.contains(where: {
                                    $0.external?.assembly == dependency.module && $0.external?.version == dependency.version
                                }) {
                                    Label("Sources saved", systemImage: "checkmark")
                                } else {
                                    Button("Download sources from Maven Central") {
                                        Task { await model.downloadJava(dependency) }
                                    }
                                    .buttonStyle(.borderless)
                                }
                            } else {
                                Text("Exact release unavailable").font(.caption)
                            }
                        }
                    }
                }
            }
        }
    }
}
