import Foundation
import Security

/// Secrets kept as generic password items in the user's keychain, one item per account. Items are never
/// synchronised to other devices, and lookups never match a synchronised item of the same name.
public struct KeychainSecretStore: SecretStore, @unchecked Sendable {
    public let service: String
    /// A specific keychain to use in place of the user's default one. Keychain objects are thread safe.
    private let keychain: SecKeychain?
    /// Runs between a failed update and the add, so tests can create the item in that gap.
    private let beforeAdd: @Sendable () -> Void

    public init(service: String = "com.neverbot.ancla.git") {
        self.service = service
        keychain = nil
        beforeAdd = {}
    }

    init(service: String, keychain: SecKeychain, beforeAdd: @escaping @Sendable () -> Void = {}) {
        self.service = service
        self.keychain = keychain
        self.beforeAdd = beforeAdd
    }

    public func read(account: String) throws -> Data? {
        var query = query(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw Self.error(status) }
        return result as? Data
    }

    /// Updates the item, or adds it when there is none. An item added by someone else between the two is updated.
    public func write(_ data: Data, account: String) throws {
        let changes: [String: Any] = [kSecValueData as String: data, kSecAttrLabel as String: label(account)]
        let update = { SecItemUpdate(query(account: account) as CFDictionary, changes as CFDictionary) }
        let status = update()
        if status == errSecSuccess { return }
        guard status == errSecItemNotFound else { throw Self.error(status) }
        beforeAdd()
        var attributes = newItemAttributes(data, account: account)
        if let keychain { attributes[kSecUseKeychain as String] = keychain }
        let added = SecItemAdd(attributes as CFDictionary, nil)
        if added == errSecSuccess { return }
        guard added == errSecDuplicateItem else { throw Self.error(added) }
        let retried = update()
        guard retried == errSecSuccess else { throw Self.error(retried) }
    }

    public func delete(account: String) throws {
        let status = SecItemDelete(query(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Self.error(status) }
    }

    /// The attributes that identify the item for `account`.
    func query(account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
        if let keychain { query[kSecMatchSearchList as String] = [keychain] }
        return query
    }

    /// Everything a new item for `account` is created with, except the keychain it goes to.
    func newItemAttributes(_ data: Data, account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecAttrLabel as String: label(account),
            kSecValueData as String: data,
        ]
    }

    private func label(_ account: String) -> String { "ancla: \(account)" }

    /// A refused permission prompt is `.keychainDenied`, so the app can ask the user to sign in again; a keychain
    /// that cannot ask now is `.keychainLocked`.
    static func error(_ status: OSStatus) -> CredentialError {
        switch status {
        case errSecUserCanceled, errSecAuthFailed: return .keychainDenied
        case errSecInteractionNotAllowed: return .keychainLocked
        default: return .keychain(status)
        }
    }
}
