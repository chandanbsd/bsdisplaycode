import SwiftUI
import UniformTypeIdentifiers
import ReaderIntelligence

/// Lists the framework rule packs in use, and imports and removes the reader's own. A pack is data in a JSON file. It
/// is checked before it is used, and nothing in it can run.
struct FrameworkRulesView: View {
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var packs: [FrameworkRulePack] = []
    @State private var isImporting = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Import Rule Pack (JSON)", systemImage: "square.and.arrow.down") { isImporting = true }
                } footer: {
                    Text("Imported rules are declarative data only. They cannot execute scripts, access the network, or read outside the open workspace.")
                }
                let imported = packs.filter { $0.origin != .builtIn }
                if !imported.isEmpty {
                    Section("Imported Rules") {
                        ForEach(imported) { pack in
                            RulePackRow(pack: pack).swipeActions {
                                Button("Remove", role: .destructive) {
                                    change { try await model.removeFrameworkRulePack(pack) }
                                }
                            }
                        }
                    }
                }
                Section("Built-in Frameworks") {
                    ForEach(packs.filter { $0.origin == .builtIn }) { RulePackRow(pack: $0) }
                }
            }
            .navigationTitle("Framework Rules")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
                change {
                    let file = FolderAccess(try result.get())
                    let data = try await Task.detached { try Data(contentsOf: file.url) }.value
                    try await model.importFrameworkRulePack(from: data)
                }
            }
            .alert("Rule Pack Error", item: $problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .task { packs = await model.frameworkRulePacks() }
        }
        .presentationSizing(.form)
    }

    private func change(_ operation: @escaping () async throws -> Void) {
        Task {
            do {
                try await operation()
                packs = await model.frameworkRulePacks()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

private struct RulePackRow: View {
    let pack: FrameworkRulePack

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(pack.displayName).font(.headline)
                Spacer()
                Text(ruleCount == 1 ? "1 rule" : "\(ruleCount) rules").font(.caption).foregroundStyle(.secondary)
            }
            Text(pack.id).font(.caption.monospaced()).foregroundStyle(.secondary)
        }
    }

    private var ruleCount: Int { pack.rules.count + pack.relations.count + pack.results.count }
}
