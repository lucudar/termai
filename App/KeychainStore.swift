import Foundation
import Security
import TermCore

/// Secrets in the iOS Keychain, available after first unlock and never synced or backed up off-device.
final class KeychainStore: SecretStore {
    private let service = "termai.secrets"

    private func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: key]
    }

    func secret(for key: String) -> String? {
        var query = query(key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Existing SecretStore callers remain source-compatible; failures are retained for presentation.
    private(set) var lastError: OSStatus?

    func setSecret(_ value: String?, for key: String) {
        let status = storeSecret(value, for: key)
        lastError = status == errSecSuccess ? nil : status
        if status != errSecSuccess {
            NotificationCenter.default.post(name: .keychainWriteFailed, object: nil,
                userInfo: ["message": "Could not save credential (Keychain status \(status)). The previous credential was kept."])
        }
    }

    /// A failed update never deletes the old credential. Callers needing confirmation use this API.
    @discardableResult
    func storeSecret(_ value: String?, for key: String) -> OSStatus {
        let lookup = query(key)
        guard let value, !value.isEmpty else {
            let status = SecItemDelete(lookup as CFDictionary)
            return status == errSecItemNotFound ? errSecSuccess : status
        }
        let changes = [kSecValueData as String: Data(value.utf8)]
        let status = SecItemUpdate(lookup as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return status }
        var attributes = lookup
        attributes[kSecValueData as String] = Data(value.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(attributes as CFDictionary, nil)
    }
}

extension Notification.Name {
    static let keychainWriteFailed = Notification.Name("TermAI.keychainWriteFailed")
}
