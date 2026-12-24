import SwiftUI
import ReaderIntelligence

/// Finds declarations and framework routes anywhere in the workspace.
struct SymbolSearchSheet: View {
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [SymbolDeclaration] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(results) { symbol in
                        Button {
                            dismiss()
                            Task { await model.open(NavigationTarget(declaration: symbol)) }
                        } label: {
                            DetailRow(
                                title: symbol.listTitle, detail: "\(symbol.filePath):\(symbol.range.line)",
                                systemImage: symbol.kind.systemImageName
                            )
                        }
                    }
                } footer: {
                    if let count = model.session?.overview.unindexedFileCount, count > 0 {
                        Text("This workspace is very large. \(count) of its files are not included in search and navigation.")
                    }
                }
            }
            .searchable(text: $query, prompt: "Search workspace symbols")
            .task(id: query) {
                let matches = await model.session?.intelligence.symbols(matching: query) ?? []
                if !Task.isCancelled { results = matches }
            }
            .navigationTitle("Symbols")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationSizing(.form)
    }
}
