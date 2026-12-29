import Foundation
import Security

/// The API keys, in the Keychain of this device only. They are not synced and not part of a backup that is restored
/// on another device.
struct ProviderKeys: Sendable {
    private static let service = "com.chandanbsd.bsdisplaycode.model-providers"

    private func query(for provider: UUID?) -> [CFString: Any] {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Self.service, kSecAttrSynchronizable: false,
        ]
        if let provider { query[kSecAttrAccount] = provider.uuidString }
        return query
    }

    func key(for provider: UUID) -> String? {
        var query = query(for: provider)
        query[kSecReturnData] = true
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func hasKey(for provider: UUID) -> Bool {
        SecItemCopyMatching(query(for: provider) as CFDictionary, nil) == errSecSuccess
    }

    func set(_ key: String, for provider: UUID) throws {
        remove(for: provider)
        var item = query(for: provider)
        item[kSecValueData] = Data(key.utf8)
        item[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw ReaderError("The key could not be saved in the Keychain (error \(status)).")
        }
    }

    func remove(for provider: UUID) { SecItemDelete(query(for: provider) as CFDictionary) }

    /// The Keychain outlives the app, so keys of an earlier installation can still be there.
    func removeAll() { SecItemDelete(query(for: nil) as CFDictionary) }
}
