import ReaderAssistant
import SwiftUI

/// Adds a provider, or changes a saved one.
struct ProviderEditor: View {
    let services: ReaderServices
    /// The saved provider, or `nil` to add one.
    let provider: ModelProvider?
    @Environment(\.dismiss) private var dismiss

    @State private var preset: ProviderPreset?
    @State private var name = ""
    @State private var format = ModelProvider.Format.openAI
    @State private var address = ""
    /// What was typed. A saved key is never shown.
    @State private var key = ""
    @State private var hasSavedKey = false
    @State private var context = ""
    @State private var chosen: Set<String> = []
    @State private var available: [ModelInfo] = []
    @State private var newModel = ""
    @State private var search = ""
    @State private var check = Check.idle
    @State private var problem: String?
    @State private var isRemoving = false

    private enum Check: Equatable {
        case idle
        case running
        case succeeded
        case failed(String)
    }

    var body: some View {
        Form {
            if provider == nil { presets }
            connection
            models
            advanced
            if let provider {
                Button("Remove Provider…", role: .destructive) { isRemoving = true }
                    .confirmationDialog("Remove \(provider.name)?", isPresented: $isRemoving, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            dismiss()
                            services.assistant.remove(provider)
                        }
                    } message: {
                        Text("Its key is deleted from this iPad. Conversations stay.")
                    }
            }
        }
        .navigationTitle(provider?.name ?? "Add Provider")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(address.isBlank || chosen.isEmpty)
            }
        }
        .alert("BS Display Code", item: $problem) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
        .onAppear(perform: load)
    }

    // MARK: - Sections

    private var presets: some View {
        Section {
            Picker("Provider", selection: $preset) {
                ForEach(ProviderPreset.all) { Text($0.name).tag(ProviderPreset?.some($0)) }
                Text("Custom").tag(ProviderPreset?.none)
            }
            .onChange(of: preset) { _, preset in
                name = preset?.name ?? ""
                format = preset?.format ?? .openAI
                address = preset?.address ?? ""
                forgetModels()
            }
        }
    }

    private var connection: some View {
        Section {
            LabeledContent("Name") {
                TextField("Name", text: $name, prompt: Text(suggestedName)).multilineTextAlignment(.trailing)
            }
            LabeledContent("Address") {
                TextField("Address", text: $address, prompt: Text("https://api.example.com/v1"))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .plainEntry()
            }
            .onChange(of: address) { check = .idle }
            LabeledContent("API Key") {
                SecureField("API Key", text: $key, prompt: Text(keyPrompt)).plainEntry()
            }
            .onChange(of: key) { check = .idle }
            if provider == nil, preset == nil {
                Picker("API Format", selection: $format) {
                    Text("OpenAI-Compatible").tag(ModelProvider.Format.openAI)
                    Text("Anthropic").tag(ModelProvider.Format.anthropic)
                }
            }
            Button(action: { Task { await checkConnection() } }) {
                HStack {
                    Text("Check Connection")
                    Spacer()
                    switch check {
                    case .running: ProgressView()
                    case .succeeded: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Connected")
                    case .idle, .failed: EmptyView()
                    }
                }
            }
            .disabled(address.isBlank || check == .running)
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if case .failed(let reason) = check { Text(reason).foregroundStyle(.red) }
                if parsedAddress?.host() == "localhost" {
                    Text("""
                        On an iPad, replace localhost with the address of the computer that runs the server, and let the server \
                        accept connections from your network.
                        """)
                }
                Text(isNewAddress && hasSavedKey
                    ? "The saved key belongs to the previous address. Enter the key for this one."
                    : "The key is kept in the Keychain of this iPad and is not shown again. A local server may not need one.")
            }
        }
    }

    private var models: some View {
        Section {
            if available.count > 12 {
                TextField("Search Models", text: $search).plainEntry(alignment: .leading)
            }
            ForEach(shownModels, id: \.self) { model in
                Button { toggle(model) } label: {
                    HStack {
                        Text(model).foregroundStyle(Color.primary)
                        Spacer()
                        if chosen.contains(model) { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
                .accessibilityAddTraits(chosen.contains(model) ? .isSelected : [])
            }
            HStack {
                TextField("Add a model by name", text: $newModel).plainEntry(alignment: .leading).onSubmit(addModel)
                Button("Add", action: addModel).disabled(newModel.isBlank)
            }
        } header: {
            Text("Models")
        } footer: {
            Text("Check the connection to list the models, then choose the ones to show in the chat.")
        }
    }

    private var advanced: some View {
        Section {
            LabeledContent("Context Size") {
                TextField("Context Size", text: $context, prompt: Text("Automatic"))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
            }
        } footer: {
            Text("""
                In tokens. Automatic uses what the provider reports, and otherwise 4096 for a local server, 128000 for OpenAI \
                or 32000. A server such as Ollama drops part of the code when this is larger than what it was started with.
                """)
        }
    }

    // MARK: - State

    private var parsedAddress: URL? { try? ProviderAddress.url(from: address, format: format) }
    private var isNewAddress: Bool { provider.map { $0.address != parsedAddress } ?? true }
    private var suggestedName: String { parsedAddress?.host() ?? "Name" }
    private var keyPrompt: String {
        hasSavedKey && !isNewAddress ? "Saved" : preset?.needsKey == true ? "Required" : "Optional"
    }

    private var shownModels: [String] {
        let all = Set(available.map(\.id)).union(chosen).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return search.isBlank ? all : all.filter { $0.localizedCaseInsensitiveContains(search) }
    }

    private func load() {
        guard address.isEmpty else { return }
        guard let provider else {
            preset = ProviderPreset.all.first
            return
        }
        name = provider.name
        format = provider.format
        address = provider.address.absoluteString
        context = provider.contextTokens.map(String.init) ?? ""
        chosen = Set(provider.models.map(\.id))
        available = provider.models
        hasSavedKey = services.assistant.hasKey(for: provider.id)
    }

    private func forgetModels() {
        chosen = []
        available = []
        check = .idle
    }

    private func toggle(_ model: String) {
        if chosen.remove(model) == nil { chosen.insert(model) }
    }

    private func addModel() {
        let model = newModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { return }
        chosen.insert(model)
        newModel = ""
    }

    /// Lists the models, which needs the address and the key and sends no code.
    private func checkConnection() async {
        check = .running
        do {
            let url = try ProviderAddress.url(from: address, format: format)
            // A saved key is for the saved address only.
            let saved = isNewAddress ? nil : provider.flatMap { services.assistant.key(for: $0.id) }
            available = try await ModelProvider.models(
                at: url, format: format, key: key.isEmpty ? saved : key.trimmed, transport: services.chatTransport
            )
            if available.count == 1 { chosen.insert(available[0].id) }
            check = .succeeded
        } catch {
            check = .failed(error.localizedDescription)
        }
    }

    private func save() {
        do {
            let url = try ProviderAddress.url(from: address, format: format)
            let known = Dictionary(available.map { ($0.id, $0) }) { first, _ in first }
            var saved = ModelProvider(
                id: provider?.id ?? UUID(), name: name.isBlank ? suggestedName : name.trimmed, format: format, address: url
            )
            saved.models = chosen.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.map { known[$0] ?? ModelInfo(id: $0) }
            saved.contextTokens = Int(context).map { max($0, 1024) }
            try services.assistant.save(saved, key: key.isEmpty ? nil : key.trimmed)
            dismiss()
        } catch {
            problem = error.localizedDescription
        }
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var isBlank: Bool { allSatisfy(\.isWhitespace) }
}

private extension View {
    /// For addresses, keys and names of models, which are not words.
    func plainEntry(alignment: TextAlignment = .trailing) -> some View {
        multilineTextAlignment(alignment)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }
}
