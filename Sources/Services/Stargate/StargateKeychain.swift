import Foundation
import Security

/// Stores an optional Bearer API key for OpenAI-compatible endpoints in the user's macOS Keychain.
/// Never writes credentials to `UserDefaults`, `dictator_state.json`, or logs.
/// During `xctest` runs (`AppEnvironment.isRunningTests`), uses an isolated in-memory slot so unit
/// tests never touch or prompt the user's system Keychain.
internal enum StargateKeychain {
    static let service = "com.jordiposthumus.dictator.stargate"
    static let account = "api_key"

    private static let testLock = NSLock()
    private static var inMemoryTestKey: String?

    static func loadAPIKey() -> String? {
        if AppEnvironment.isRunningTests {
            testLock.lock()
            defer { testLock.unlock() }
            return inMemoryTestKey
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return nil
        }
        return key
    }

    @discardableResult
    static func saveAPIKey(_ rawKey: String) -> Bool {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            deleteAPIKey()
            return true
        }

        if AppEnvironment.isRunningTests {
            testLock.lock()
            inMemoryTestKey = trimmed
            testLock.unlock()
            return true
        }

        let data = Data(trimmed.utf8)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let updateAttrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked
        ]

        let updateStatus = SecItemUpdate(matchQuery as CFDictionary, updateAttrs as CFDictionary)
        if updateStatus == errSecSuccess {
            return true
        }

        var addQuery = matchQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    static func deleteAPIKey() {
        if AppEnvironment.isRunningTests {
            testLock.lock()
            inMemoryTestKey = nil
            testLock.unlock()
            return
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func hasStoredAPIKey() -> Bool {
        loadAPIKey() != nil
    }
}
