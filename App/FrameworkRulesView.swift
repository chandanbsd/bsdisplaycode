import SwiftUI
import UniformTypeIdentifiers
import ReaderIntelligence

/// Manages built-in, community, and user-imported declarative framework rule packs.
/// Rules are strictly data-only JSON with validation; no scripts or executable plugins are allowed.
struct FrameworkRulesView: View {
    let model: ReaderModel
    @Environment(\.dismiss) private var dismiss
    @State private var packs: [FrameworkRulePack] = []
    @State private var importing = false
    @State private var importError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Import Rule Pack (JSON)", systemImage: "square.and.arrow.down") {
                        importing = true
                    }
                } footer: {
                    Text("Imported rules are declarative data only. They cannot execute scripts, access the network, or read outside the open workspace.")
                }

                let userPacks = packs.filter { $0.origin != .builtIn }
                if !userPacks.isEmpty {
                    Section("Imported Rules") {
                        ForEach(userPacks) { pack in
                            packRow(pack, removable: true)
                        }
                    }
                }

                Section("Built-in Frameworks") {
                    ForEach(packs.filter { $0.origin == .builtIn }) { pack in
                        packRow(pack, removable: false)
                    }
                }
            }
            .navigationTitle("Framework Rules")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    Task {
                        let access = FolderAccess(url)
                        do {
                            let data = try Data(contentsOf: access.url)
                            try await model.importFrameworkRulePack(from: data)
                            packs = await model.allFrameworkRulePacks()
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .alert("Rule Pack Error", isPresented: Binding(
                get: { importError != nil },
                set: { if !$0 { importError = nil } }
            )) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .task {
                packs = await model.allFrameworkRulePacks()
            }
        }
        .presentationSizing(.form)
    }

    private func packRow(_ pack: FrameworkRulePack, removable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(pack.displayName)
                    .font(.headline)
                Spacer()
                Text({ () -> String in
                    let count = pack.rules.count + pack.relations.count
                    return count == 1 ? "1 rule" : "\(count) rules"
                }())
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(pack.id)
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
        }
        .swipeActions(allowsFullSwipe: true) {
            if removable {
                Button("Remove", role: .destructive) {
                    Task {
                        do {
                            try await model.removeFrameworkRulePack(id: pack.id)
                            packs = await model.allFrameworkRulePacks()
                        } catch {
                            importError = error.localizedDescription
                        }
                    }
                }
            }
        }
    }
}

/// Shows documentation, type hierarchy, call hierarchy, and workspace references for a declaration.
struct SymbolDetailsView: View {
    let symbol: SymbolDeclaration
    let model: ReaderModel
    let origin: ReadingLocation
    @Environment(\.dismiss) private var dismiss
    @State private var typeHierarchy: TypeHierarchy?
    @State private var callHierarchy: CallHierarchy?
    @State private var references: [NavigationTarget] = []

    var body: some View {
        NavigationStack {
            List {
                Section("Declaration") {
                    LabeledContent("Symbol", value: symbol.qualifiedName)
                    LabeledContent("Kind", value: symbol.kind.rawValue)
                    LabeledContent("Location", value: "\(symbol.filePath):\(symbol.range.line)")
                    if let signature = symbol.signature, !signature.isEmpty {
                        Text(signature)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                    if let doc = symbol.documentation, !doc.isEmpty {
                        Text(doc)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                if let th = typeHierarchy, !th.supertypes.isEmpty || !th.subtypes.isEmpty {
                    Section("Type Hierarchy") {
                        ForEach(th.supertypes) { target in
                            targetButton(target, prefix: "Conforms to / Inherits")
                        }
                        ForEach(th.subtypes) { target in
                            targetButton(target, prefix: "Subtype / Conformer")
                        }
                    }
                }

                if let ch = callHierarchy, !ch.callers.isEmpty || !ch.callees.isEmpty {
                    Section("Call Hierarchy") {
                        ForEach(ch.callers) { target in
                            targetButton(target, prefix: "Caller")
                        }
                        ForEach(ch.callees) { target in
                            targetButton(target, prefix: "Callee")
                        }
                    }
                }

                if !references.isEmpty {
                    Section("References (\(references.count))") {
                        ForEach(references) { target in
                            targetButton(target, prefix: nil)
                        }
                    }
                }
            }
            .navigationTitle(symbol.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                typeHierarchy = await model.typeHierarchy(for: symbol)
                callHierarchy = await model.callHierarchy(for: symbol)
                references = await model.findReferences(to: symbol)
            }
        }
        .presentationSizing(.form)
    }

    private func targetButton(_ target: NavigationTarget, prefix: String?) -> some View {
        Button {
            dismiss()
            Task { await model.openCandidate(target, from: origin) }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if let prefix {
                        Text(prefix)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    Text(target.title)
                }
                Text(target.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
