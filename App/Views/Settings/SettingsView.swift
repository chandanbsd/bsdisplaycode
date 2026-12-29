import ReaderAssistant
import SwiftUI

/// The settings for asking models about code.
struct SettingsView: View {
    let services: ReaderServices
    @Environment(ReaderModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var isAdding = false
    @State private var isAskingAboutHistory = false
    @State private var isDeletingHistory = false
    @State private var hasHistory = false

    private var settings: AssistantSettings { services.assistant }

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section {
                    Toggle("AI Features", isOn: $settings.isEnabled.animation())
                } footer: {
                    Text("""
                        Ask a language model about the code you are reading. Code leaves this iPad only when you ask a question \
                        and have agreed to who receives it.
                        """)
                }
                if settings.isEnabled {
                    providers
                    if let workspace = model.workspace { workspaceSection(workspace) }
                    history
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: ModelProvider.ID.self) { id in
                if let provider = settings.provider(id) { ProviderEditor(services: services, provider: provider) }
            }
            .navigationDestination(isPresented: $isAdding) { ProviderEditor(services: services, provider: nil) }
        }
        .presentationSizing(.form)
        .task { hasHistory = await !services.conversations.isEmpty }
    }

    private var providers: some View {
        Section {
            DetailRow(
                title: OnDeviceModel.name,
                detail: OnDeviceModel.unavailability ?? "Free and private. Best for short questions about a few lines."
            )
            .foregroundStyle(OnDeviceModel.isAvailable ? .primary : .secondary)
            .accessibilityElement(children: .combine)
            ForEach(settings.providers) { provider in
                NavigationLink(value: provider.id) {
                    DetailRow(title: provider.name, detail: summary(of: provider))
                }
            }
            Button("Add Provider…") { isAdding = true }
        } header: {
            Text("Models")
        } footer: {
            Text("""
                Use a provider you have an API key for, or a server of your own, such as Ollama. Providers bill you directly, so \
                set a spending limit with them.
                """)
        }
    }

    private func summary(of provider: ModelProvider) -> String {
        let models = provider.models.count == 1 ? provider.models[0].id : "\(provider.models.count) models"
        return "\(provider.address.host() ?? "") · \(models)"
    }

    private func workspaceSection(_ workspace: SourceWorkspace) -> some View {
        Section(workspace.repository == nil ? "This Folder" : "This Repository") {
            Toggle("Use AI in \(workspace.name)", isOn: Binding(
                get: { !settings.isExcluded(workspace.identity) },
                set: { settings.setExcluded(!$0, workspace.identity) }
            ))
        }
    }

    private var history: some View {
        Section {
            Toggle("Conversation History", isOn: Binding(
                get: { settings.keepsHistory },
                set: { keeps in
                    settings.keepsHistory = keeps
                    if !keeps, hasHistory { isAskingAboutHistory = true }
                }
            ))
            .confirmationDialog("Keep the saved conversations?", isPresented: $isAskingAboutHistory, titleVisibility: .visible) {
                Button("Delete Them", role: .destructive, action: deleteHistory)
                Button("Keep Them") {}
            } message: {
                Text("New conversations will not be saved.")
            }
            if hasHistory {
                Button("Delete All Conversations…", role: .destructive) { isDeletingHistory = true }
                    .confirmationDialog(
                        "Delete all conversations?", isPresented: $isDeletingHistory, titleVisibility: .visible
                    ) {
                        Button("Delete All", role: .destructive, action: deleteHistory)
                    } message: {
                        Text("This covers every repository and folder, and cannot be undone.")
                    }
            }
        } header: {
            Text("History")
        } footer: {
            Text("Conversations are saved on this iPad only, without backups. When this is off, a conversation lasts until you start another one or leave the project.")
        }
    }

    private func deleteHistory() {
        Task {
            do {
                try await services.conversations.deleteAll()
                model.session?.assistant.forgetAll()
                hasHistory = false
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }
}
