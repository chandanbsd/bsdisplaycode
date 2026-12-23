import SwiftUI
import ReaderIntelligence

/// Lets the person choose between places that fit a name equally well.
struct CandidatesSheet: View {
    let candidates: NavigationCandidates
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section { Text(candidates.reason).font(.subheadline).foregroundStyle(.secondary) }
                Section("Candidates") {
                    ForEach(candidates.targets) { target in
                        Button {
                            dismiss()
                            Task { await model.open(target, from: candidates.origin) }
                        } label: {
                            DetailRow(
                                title: target.title, detail: target.subtitle, systemImage: target.symbolKind.systemImageName
                            )
                        }
                    }
                }
            }
            .navigationTitle("Choose Destination")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationSizing(.form)
    }
}
