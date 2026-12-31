import Foundation
import Security

/// Le jeton ClickUp, dans le Trousseau de session (voir `KeychainToken`).
enum ClickUpKeychain {
    nonisolated static let item = KeychainToken(service: "com.guillaumeprost.notch.clickup-token")
    /// Élément des versions 1.2.0 et avant, écrit par l'app.
    private nonisolated static let legacyService = "com.guillaumeprost.notch.clickup"

    /// Le jeton enregistré, `nil` s'il n'y en a pas.
    nonisolated static func read() async -> String? {
        if let token = await item.read() { return token }
        // Ancien élément : lu une dernière fois (le Trousseau peut encore demander), puis déplacé.
        guard let legacy = await Task.detached(operation: { readLegacy() }).value else { return nil }
        if await item.save(legacy) { deleteLegacy() }
        return legacy
    }

    nonisolated static func delete() async {
        await item.delete()
        deleteLegacy()
    }

    // MARK: - Ancien élément

    private nonisolated static var legacyQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: legacyService,
            kSecAttrAccount as String: KeychainToken.account,
        ]
    }

    private nonisolated static func readLegacy() -> String? {
        var query = legacyQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    private nonisolated static func deleteLegacy() {
        SecItemDelete(legacyQuery as CFDictionary)
    }
}
