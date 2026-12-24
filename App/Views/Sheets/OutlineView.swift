import SwiftUI
import ReaderIntelligence

/// The declarations of one file, nested as they are written.
struct OutlineView: View {
    let file: SourceFile
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var nodes: [OutlineNode] = []
    @State private var inspected: SymbolDeclaration?

    var body: some View {
        NavigationStack {
            List(nodes) { node in
                OutlineRow(node: node, open: open) { inspected = $0 }
            }
            .navigationDestination(item: $inspected) { symbol in
                SymbolDetailsView(symbol: symbol, open: open)
            }
            .task { nodes = await model.session?.intelligence.outline(of: file.path) ?? [] }
            .navigationTitle("Outline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationSizing(.form)
    }

    private func open(_ target: NavigationTarget) {
        dismiss()
        Task { await model.open(target) }
    }
}

private struct OutlineRow: View {
    let node: OutlineNode
    let open: (NavigationTarget) -> Void
    let inspect: (SymbolDeclaration) -> Void

    var body: some View {
        if node.children.isEmpty {
            label
        } else {
            DisclosureGroup {
                ForEach(node.children) { OutlineRow(node: $0, open: open, inspect: inspect) }
            } label: { label }
        }
    }

    private var label: some View {
        HStack {
            Button(node.declaration.listTitle, systemImage: node.declaration.kind.systemImageName) {
                open(NavigationTarget(declaration: node.declaration))
            }
            .buttonStyle(.plain)
            Spacer()
            Button("Details", systemImage: "info.circle") { inspect(node.declaration) }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
    }
}
