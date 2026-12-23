import SwiftUI

/// What the window is doing, and what could not be downloaded, over the bottom of the reading area.
struct StatusBar: View {
    @Environment(ReaderModel.self) private var model
    @State private var showsFailures = false

    var body: some View {
        VStack(spacing: 0) {
            if let activity = model.activity {
                StatusCapsule { ProgressView().controlSize(.small); Text(activity.rawValue) }
            }
            if let session = model.session { packages(of: session) }
        }
    }

    @ViewBuilder
    private func packages(of session: WorkspaceSession) -> some View {
        switch session.packages {
        case .downloading(let finished, let total) where total > 0:
            StatusCapsule {
                ProgressView().controlSize(.small)
                Text("Downloading packages \(finished) of \(total)").monospacedDigit()
            }
        case .incomplete(let failures):
            Button { showsFailures = true } label: {
                StatusCapsule {
                    Image(systemName: "exclamationmark.triangle")
                    Text(failures.count == 1 ? "1 download failed" : "\(failures.count) downloads failed")
                }
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showsFailures) {
                DownloadFailuresView(failures: failures) { session.downloadPackages() }
            }
        case .ready, .downloading:
            EmptyView()
        }
    }
}

private struct StatusCapsule<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 9) { content }
            .font(.footnote)
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .background(.regularMaterial, in: Capsule())
            .padding(.bottom, 12)
            .accessibilityElement(children: .combine)
    }
}

private struct DownloadFailuresView: View {
    let failures: [CSharpAnalyzer.DownloadFailure]
    let tryAgain: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(failures) { failure in
                DetailRow(title: failure.name, detail: failure.reason)
                    .accessibilityElement(children: .combine)
            }
            .navigationTitle("Not Downloaded")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Try Again") {
                        dismiss()
                        tryAgain()
                    }
                }
            }
        }
        .frame(idealWidth: 380, idealHeight: 340)
    }
}
