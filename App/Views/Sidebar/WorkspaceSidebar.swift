import SwiftUI

/// The projects found in the open workspace, and its files.
struct WorkspaceSidebar: View {
    let session: WorkspaceSession
    @Environment(ReaderModel.self) private var model

    var body: some View {
        List {
            JavaProjectSection(summary: session.overview.java)
            AppleProjectSection(summary: session.overview.apple)
            PythonProjectSection(session: session)
            RustProjectSection(session: session)
            GoProjectSection(session: session)
            ElixirProjectSection(session: session)
            LuaProjectSection(summary: session.overview.lua)
            if !session.overview.frameworks.isEmpty {
                Section("Frameworks") {
                    ForEach(session.overview.frameworks) { SidebarLabel($0.displayName, systemImage: "square.stack.3d.up") }
                }
            }
            Section("Files") {
                OutlineGroup(session.fileTree, children: \.children, content: row)
            }
        }
        .listStyle(.sidebar)
        .navigationTitle(session.workspace.name)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Library", systemImage: "books.vertical") { model.showLibrary() }
                    .disabled(!model.isIdle)
            }
        }
    }

    @ViewBuilder
    private func row(for node: FileNode) -> some View {
        if let file = node.file {
            let isOpen = model.isOpen(file)
            Button { Task { await model.open(file) } } label: {
                Label { Text(file.name).lineLimit(1) } icon: {
                    Image(systemName: file.language?.symbolImageName ?? "doc.plaintext").foregroundStyle(.tint)
                }
            }
            .foregroundStyle(.primary)
            .listRowBackground(isOpen ? Color.accentColor.opacity(0.14) : Color.clear)
            .accessibilityAddTraits(isOpen ? .isSelected : [])
            .disabled(!model.isIdle)
        } else {
            Label(node.name, systemImage: "folder")
        }
    }
}

/// A line in a project section.
struct SidebarLabel: View {
    let title: String
    let detail: String?
    let systemImage: String

    init(_ title: String, detail: String? = nil, systemImage: String) {
        self.title = title
        self.detail = detail
        self.systemImage = systemImage
    }

    var body: some View {
        DetailRow(title: title, detail: detail, systemImage: systemImage, detailFont: .caption2).font(.subheadline)
    }
}

/// A line that opens the manifest it describes.
struct ManifestButton: View {
    let path: String
    var title: String?
    var detail: String?
    let systemImage: String
    @Environment(ReaderModel.self) private var model

    var body: some View {
        Button { Task { await model.openFile(at: path) } } label: {
            SidebarLabel(title ?? (path as NSString).lastPathComponent, detail: detail, systemImage: systemImage)
        }
        .foregroundStyle(.primary)
        .disabled(!model.isIdle)
    }
}
