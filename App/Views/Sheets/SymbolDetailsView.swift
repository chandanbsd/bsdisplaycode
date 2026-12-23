import SwiftUI
import ReaderIntelligence

/// A declaration's documentation, the types and calls around it, and where it is used.
struct SymbolDetailsView: View {
    let symbol: SymbolDeclaration
    let open: (NavigationTarget) -> Void
    @Environment(ReaderModel.self) private var model
    @State private var types: TypeHierarchy?
    @State private var calls: CallHierarchy?
    @State private var references: [NavigationTarget] = []

    var body: some View {
        List {
            declaration
            section("Conforms To or Inherits", types?.supertypes)
            section("Subtypes and Conforming Types", types?.subtypes)
            section("Callers", calls?.callers)
            section("Calls", calls?.callees)
            section("References (\(references.count))", references)
        }
        .navigationTitle(symbol.name)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard let intelligence = model.session?.intelligence else { return }
            types = await intelligence.typeHierarchy(for: symbol)
            calls = await intelligence.callHierarchy(for: symbol)
            references = await intelligence.references(to: symbol)
        }
    }

    private var declaration: some View {
        Section("Declaration") {
            LabeledContent("Symbol", value: symbol.qualifiedName)
            LabeledContent("Kind", value: symbol.kind.rawValue)
            LabeledContent("Location", value: "\(symbol.filePath):\(symbol.range.line)")
            if let signature = symbol.signature, !signature.isEmpty {
                Text(signature).font(.caption.monospaced()).textSelection(.enabled)
            }
            if let documentation = symbol.documentation, !documentation.isEmpty {
                Text(documentation).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ targets: [NavigationTarget]?) -> some View {
        if let targets, !targets.isEmpty {
            Section(title) {
                ForEach(targets) { target in
                    Button { open(target) } label: { DetailRow(title: target.title, detail: target.subtitle) }
                }
            }
        }
    }
}
