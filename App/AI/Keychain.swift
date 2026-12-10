import Foundation
import Security

/// Secrets in the Keychain only (this device, after first unlock, never synced): the OpenAI API key and the
/// ChatGPT sign-in records. Never logged.
enum Keychain {
    private static let service = "com.quinton.sift"
    static let apiKeyAccount = "openai-api-key"

    static func read(_ account: String = apiKeyAccount) -> String? {
        readData(account).flatMap { String(data: $0, encoding: .utf8) }
    }

    @discardableResult
    static func write(_ value: String, _ account: String = apiKeyAccount) -> Bool {
        writeData(Data(value.utf8), account)
    }

    static func readData(_ account: String) -> Data? {
        var query = base(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    /// Update in place, else add. No delete first, so a failed write never loses the old value.
    @discardableResult
    static func writeData(_ data: Data, _ account: String) -> Bool {
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(base(account) as CFDictionary, attributes as CFDictionary)
        if status == errSecSuccess { return true }
        guard status == errSecItemNotFound else { return false }
        var add = base(account)
        add.merge(attributes) { $1 }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func readJSON<T: Decodable>(_ type: T.Type, _ account: String) -> T? {
        readData(account).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    @discardableResult
    static func writeJSON<T: Encodable>(_ value: T, _ account: String) -> Bool {
        guard let data = try? JSONEncoder().encode(value) else { return false }
        return writeData(data, account)
    }

    @discardableResult
    static func delete(_ account: String = apiKeyAccount) -> Bool {
        let status = SecItemDelete(base(account) as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }

    static var hasAPIKey: Bool { !(read() ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private static func base(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account,
         kSecAttrSynchronizable as String: kCFBooleanFalse as Any]
    }
}
