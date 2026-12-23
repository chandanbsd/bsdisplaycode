import SwiftUI

/// The saved repositories, and the ways to open something new.
struct LibrarySidebar: View {
    @Binding var isCloning: Bool
    @Binding var isChoosingFolder: Bool
    @Environment(ReaderModel.self) private var model
    @State private var removing: SavedRepository?

    var body: some View {
        List {
            Section {
                Button("Clone Repository", systemImage: "arrow.down.to.line") { isCloning = true }
                Button("Open Folder", systemImage: "folder") { isChoosingFolder = true }
            }
            if !model.repositories.isEmpty {
                Section("Downloaded") {
                    ForEach(model.repositories, content: row)
                }
            }
        }
        .disabled(!model.isIdle)
        .listStyle(.sidebar)
        .navigationTitle("Library")
        .alert("Remove Repository?", item: $removing) { repository in
            Button("Remove", role: .destructive) { Task { await model.remove(repository) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The downloaded copy of \($0.name) will be removed from this iPad.")
        }
    }

    private func row(for repository: SavedRepository) -> some View {
        Button { Task { await model.open(repository: repository) } } label: {
            DetailRow(
                title: repository.name, detail: "\(repository.remote.host() ?? "") · \(repository.branch)",
                systemImage: "externaldrive"
            )
        }
        .swipeActions {
            Button("Remove", role: .destructive) { removing = repository }
        }
        .contextMenu {
            Button("Remove Download", systemImage: "trash", role: .destructive) { removing = repository }
        }
    }
}
