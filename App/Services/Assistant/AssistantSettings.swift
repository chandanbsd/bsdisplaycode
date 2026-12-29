import Foundation
import Observation
import ReaderAssistant
import ReaderIntelligence

/// A model the person can pick in the chat.
enum ModelChoice: Codable, Hashable {
    /// Apple's model on this iPad.
    case onDevice
    case provider(UUID, model: String)
}

/// Whether Apple's on-device model can be used here.
enum OnDeviceModel {
    static let name = "Apple On-Device"

    static var unavailability: String? {
        guard #available(iOS 26, *) else { return "It needs iPadOS 26 or later." }
        return OnDeviceClient.unavailability
    }

    static var isAvailable: Bool { unavailability == nil }
}

/// Whether and how models may be asked about code. It is all off until the person turns it on.
@Observable @MainActor
final class AssistantSettings {
    private enum Key {
        static let isEnabled = "assistantEnabled"
        static let keepsHistory = "assistantKeepsHistory"
        static let providers = "assistantProviders"
        static let choice = "assistantModel"
        static let excluded = "assistantExcludedWorkspaces"
        static let cannotSearch = "assistantModelsWithoutLookups"
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let keys = ProviderKeys()

    var isEnabled: Bool { didSet { defaults.set(isEnabled, forKey: Key.isEnabled) } }
    /// Whether conversations are saved on the iPad.
    var keepsHistory: Bool { didSet { defaults.set(keepsHistory, forKey: Key.keepsHistory) } }
    private(set) var providers: [ModelProvider] { didSet { save(providers, forKey: Key.providers) } }
    private var savedChoice: ModelChoice? { didSet { save(savedChoice, forKey: Key.choice) } }
    /// The workspaces that nothing may be asked about.
    private var excluded: Set<String> { didSet { defaults.set(excluded.sorted(), forKey: Key.excluded) } }
    /// The models that turned out not to support lookups.
    private var cannotSearch: Set<String> { didSet { defaults.set(cannotSearch.sorted(), forKey: Key.cannotSearch) } }

    init() {
        isEnabled = defaults.bool(forKey: Key.isEnabled)
        keepsHistory = defaults.object(forKey: Key.keepsHistory) as? Bool ?? true
        excluded = Set(defaults.stringArray(forKey: Key.excluded) ?? [])
        cannotSearch = Set(defaults.stringArray(forKey: Key.cannotSearch) ?? [])
        providers = Self.load(from: defaults, forKey: Key.providers) ?? []
        savedChoice = Self.load(from: defaults, forKey: Key.choice)
        if providers.isEmpty { keys.removeAll() }
    }

    private static func load<Value: Decodable>(from defaults: UserDefaults, forKey key: String) -> Value? {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Value.self, from: $0) }
    }

    private func save(_ value: some Encodable, forKey key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    // MARK: - Workspaces

    func isAvailable(in workspace: WorkspaceIdentity) -> Bool { isEnabled && !isExcluded(workspace) }
    func isExcluded(_ workspace: WorkspaceIdentity) -> Bool { excluded.contains(workspace.key) }

    func setExcluded(_ isExcluded: Bool, _ workspace: WorkspaceIdentity) {
        if isExcluded { excluded.insert(workspace.key) } else { excluded.remove(workspace.key) }
    }

    // MARK: - Models

    var choices: [ModelChoice] {
        (OnDeviceModel.isAvailable ? [.onDevice] : []) + providers.flatMap { provider in provider.models.map { .provider(provider.id, model: $0.id) } }
    }

    /// The chosen model, or the first one when the chosen one is gone.
    var choice: ModelChoice? {
        get { savedChoice.flatMap { choices.contains($0) ? $0 : nil } ?? choices.first }
        set { savedChoice = newValue }
    }

    func title(of choice: ModelChoice) -> String {
        switch choice {
        case .onDevice: OnDeviceModel.name
        case .provider(let id, let model): "\(model) · \(provider(id)?.name ?? "")"
        }
    }

    /// How much a model takes in.
    func contextTokens(of choice: ModelChoice) -> Int? {
        switch choice {
        case .onDevice: if #available(iOS 26, *) { OnDeviceClient().contextTokens } else { nil }
        case .provider(let id, let model): provider(id)?.contextTokens(of: model)
        }
    }

    /// Whether a model can look up code by itself, as far as is known.
    func canSearch(_ choice: ModelChoice) -> Bool {
        switch choice {
        case .onDevice: false
        case .provider(let id, let model): !cannotSearch.contains("\(id)/\(model)")
        }
    }

    func setCannotSearch(_ choice: ModelChoice) {
        if case .provider(let id, let model) = choice { cannotSearch.insert("\(id)/\(model)") }
    }

    func provider(_ id: UUID) -> ModelProvider? { providers.first { $0.id == id } }

    // MARK: - Providers

    /// Adds or changes a provider. `key` is `nil` to keep the saved one, which a changed address does not get.
    func save(_ provider: ModelProvider, key: String?) throws {
        var provider = provider
        let previous = self.provider(provider.id)
        if let previous, previous.address != provider.address { keys.remove(for: provider.id) }
        provider.approvedAddress = previous?.approvedAddress == provider.address ? provider.address : nil
        if let key { if key.isEmpty { keys.remove(for: provider.id) } else { try keys.set(key, for: provider.id) } }
        if let index = providers.firstIndex(where: { $0.id == provider.id }) {
            providers[index] = provider
        } else {
            providers.append(provider)
        }
    }

    func remove(_ provider: ModelProvider) {
        keys.remove(for: provider.id)
        providers.removeAll { $0.id == provider.id }
    }

    /// Records that code may be sent to a provider, at the address it has now.
    func approve(_ id: UUID) {
        guard let index = providers.firstIndex(where: { $0.id == id }) else { return }
        providers[index].approvedAddress = providers[index].address
    }

    func hasKey(for provider: UUID) -> Bool { keys.hasKey(for: provider) }
    func key(for provider: UUID) -> String? { keys.key(for: provider) }
}
