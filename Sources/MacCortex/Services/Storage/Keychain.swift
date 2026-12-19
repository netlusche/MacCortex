import Foundation
import Security

/// Geheimnisse (z. B. der TMDb-Schlüssel) im Schlüsselbund des Nutzers – nie in den Einstellungen.
enum Keychain {
    static let service = "com.netlusche.MacCortex"

    enum ReadResult: Equatable {
        case found(String)
        case notFound
        /// Abfrage abgelehnt oder geschlossen bzw. kein Zugriff (z. B. nach einer Neuinstallation).
        case denied(OSStatus)
    }

    /// Liest den Wert und unterscheidet „nicht vorhanden“ von „kein Zugriff“.
    static func readResult(_ account: String) -> ReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data, let value = String(data: data, encoding: .utf8), !value.isEmpty else { return .notFound }
            return .found(value)
        case errSecItemNotFound:
            return .notFound
        default:
            return .denied(status)
        }
    }

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Speichert den Wert; leer oder `nil` löscht ihn.
    @discardableResult
    static func save(_ value: String?, for account: String) -> Bool {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(base as CFDictionary)
        guard let value, !value.isEmpty else { return true }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
