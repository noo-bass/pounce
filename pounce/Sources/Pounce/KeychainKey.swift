import Foundation
import LocalAuthentication
import Security

/// The Gemini API key, kept in the login Keychain so it never sits in a file in the app or the repo.
enum KeychainKey {
    /// One key per app identity, so Pounce and Pounce Dev never ask for each other's key. (The first builds saved it
    /// under plain "com.noo-bass.pounce"; that item is left alone, since reading it would trigger a password prompt.)
    private static let service = (Bundle.main.bundleIdentifier ?? "com.noo-bass.pounce") + ".gemini"
    private static let account = "gemini-api-key"

    /// Never shows a password prompt: if macOS would need one (the item belongs to a differently signed copy),
    /// this returns nil and the launch screen simply asks for the key again.
    static func read() -> String? {
        let noPrompts = LAContext()
        noPrompts.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: noPrompts,
            // The context covers Touch ID style prompts; this older flag also covers the "wants to use your confidential
            // information" prompt of the login keychain. Deprecated, but still honoured.
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        let key = String(decoding: data, as: UTF8.self)
        return key.isEmpty ? nil : key
    }

    /// Replaces any saved key. Returns false if the Keychain refused.
    @discardableResult
    static func save(_ key: String) -> Bool {
        let identity: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(identity as CFDictionary)
        var item = identity
        item[kSecValueData as String] = Data(key.utf8)
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}
