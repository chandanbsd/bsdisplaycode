import SwiftUI
import ReaderIntelligence

/// Offers official documentation for a symbol whose source cannot be shown.
struct DocumentationSheet: View {
    let fallback: ExternalSymbolFallback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                Section { Text(fallback.reason).font(.subheadline).foregroundStyle(.secondary) }
                if !fallback.links.isEmpty {
                    Section("Official Documentation") {
                        ForEach(fallback.links) { link in
                            Button(link.title, systemImage: "safari") { openURL(link.url) }
                        }
                    }
                }
            }
            .navigationTitle(fallback.symbolName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationSizing(.form)
    }
}
