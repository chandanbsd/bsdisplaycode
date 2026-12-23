import SwiftUI

struct BranchPicker: View {
    let session: WorkspaceSession
    let repository: SavedRepository
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(session.branches, id: \.self) { branch in
                        Button {
                            dismiss()
                            Task { await model.selectBranch(branch) }
                        } label: { row(for: branch) }
                    }
                }
                Section {
                    Button("Refresh Branches", systemImage: "arrow.clockwise") {
                        Task { await model.refreshBranches() }
                    }
                }
            }
            .disabled(!model.isIdle)
            .navigationTitle("Branches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .frame(idealWidth: 320, idealHeight: 340)
    }

    private func row(for branch: String) -> some View {
        HStack {
            Text(branch)
            Spacer()
            if branch == repository.branch {
                Image(systemName: "checkmark").accessibilityLabel("Current branch")
            } else if repository.cachedRevisions[branch] != nil {
                Image(systemName: "externaldrive").foregroundStyle(.secondary).accessibilityLabel("Downloaded")
            }
        }
    }
}
