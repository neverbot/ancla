@testable import AnclaGit
import Foundation
import Security
import Testing

@Suite struct SecretStoreTests {
    @Test func memoryStoreWritesReadsAndDeletes() throws {
        let store = MemorySecretStore()
        #expect(try store.read(account: "github.com") == nil)
        try store.write(Data("one".utf8), account: "github.com")
        try store.write(Data("two".utf8), account: "github.com")
        try store.write(Data("other".utf8), account: "gitlab.com")
        #expect(try store.read(account: "github.com") == Data("two".utf8))
        try store.delete(account: "github.com")
        try store.delete(account: "github.com")
        #expect(try store.read(account: "github.com") == nil)
        #expect(try store.read(account: "gitlab.com") == Data("other".utf8))
    }

    @Test func queriesNeverMatchSynchronisedItems() {
        let store = KeychainSecretStore(service: "com.neverbot.ancla.test")
        let query = store.query(account: "github.com")
        #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecAttrService as String] as? String == "com.neverbot.ancla.test")
        #expect(query[kSecAttrAccount as String] as? String == "github.com")
        #expect(query[kSecAttrSynchronizable as String] as? Bool == false)
    }

    @Test func newItemsStayOnThisDevice() {
        let store = KeychainSecretStore(service: "com.neverbot.ancla.test")
        let attributes = store.newItemAttributes(Data("x".utf8), account: "github.com")
        #expect(attributes[kSecAttrSynchronizable as String] as? Bool == false)
        let accessible = attributes[kSecAttrAccessible as String] as? String
        #expect(accessible == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        #expect(attributes[kSecAttrLabel as String] as? String == "ancla: github.com")
        #expect(attributes[kSecValueData as String] as? Data == Data("x".utf8))
    }

    @Test(arguments: [errSecUserCanceled, errSecAuthFailed])
    func deniedPromptsAreReportedAsDenied(status: OSStatus) {
        #expect(KeychainSecretStore.error(status) == .keychainDenied)
    }

    @Test func aLockedKeychainIsReportedAsLocked() {
        #expect(KeychainSecretStore.error(errSecInteractionNotAllowed) == .keychainLocked)
    }

    @Test func anItemAddedMeanwhileIsUpdated() throws {
        let scratch = try Scratch()
        let keychain = try ThrowawayKeychain(in: scratch.url)
        defer { keychain.delete() }
        let service = "com.neverbot.ancla.test.\(UUID().uuidString)"
        let other = KeychainSecretStore(service: service, keychain: keychain.reference)
        let store = KeychainSecretStore(
            service: service, keychain: keychain.reference,
            beforeAdd: { try? other.write(Data("test-token-1".utf8), account: "git.example.invalid") }
        )
        try store.write(Data("test-token-2".utf8), account: "git.example.invalid")
        #expect(try store.read(account: "git.example.invalid") == Data("test-token-2".utf8))
        try store.delete(account: "git.example.invalid")
    }

    @Test func otherFailuresKeepTheirStatus() {
        #expect(KeychainSecretStore.error(errSecDuplicateItem) == .keychain(errSecDuplicateItem))
    }

    /// Runs against a keychain file created for the test in a temporary folder, so the login keychain is never
    /// touched.
    @Test func keychainStoreRoundTripsInAThrowawayKeychain() throws {
        let scratch = try Scratch()
        let keychain = try ThrowawayKeychain(in: scratch.url)
        defer { keychain.delete() }
        let store = KeychainSecretStore(service: "com.neverbot.ancla.test.\(UUID().uuidString)", keychain: keychain.reference)

        #expect(try store.read(account: "git.example.invalid") == nil)
        try store.write(Data("test-token-1".utf8), account: "git.example.invalid")
        #expect(try store.read(account: "git.example.invalid") == Data("test-token-1".utf8))
        try store.write(Data("test-token-2".utf8), account: "git.example.invalid")
        #expect(try store.read(account: "git.example.invalid") == Data("test-token-2".utf8))

        let attributes = try #require(keychain.attributes(service: store.service, account: "git.example.invalid"))
        let synchronised = (attributes[kSecAttrSynchronizable as String] as? Bool) ?? false
        #expect(synchronised == false)
        #expect(attributes[kSecAttrLabel as String] as? String == "ancla: git.example.invalid")

        try store.delete(account: "git.example.invalid")
        try store.delete(account: "git.example.invalid")
        #expect(try store.read(account: "git.example.invalid") == nil)
    }
}

/// A keychain file in a temporary folder, outside the user's search list.
private struct ThrowawayKeychain {
    let reference: SecKeychain

    init(in folder: URL) throws {
        let files: any KeychainFiles = FileKeychains()
        reference = try files.create(at: folder.appendingPathComponent("test.keychain-db").path)
    }

    func delete() {
        let files: any KeychainFiles = FileKeychains()
        files.delete(reference)
    }

    func attributes(service: String, account: String) -> [String: Any]? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecMatchSearchList as String: [reference],
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? [String: Any]
    }
}

/// Creates and deletes keychain files. Only the file-based keychain calls make one, and the system marks them
/// deprecated; reaching them through this protocol keeps that notice to their one use here.
private protocol KeychainFiles {
    func create(at path: String) throws -> SecKeychain
    func delete(_ keychain: SecKeychain)
}

private struct FileKeychains: KeychainFiles {
    @available(macOS, deprecated: 10.10)
    func create(at path: String) throws -> SecKeychain {
        let password = "test-password"
        var created: SecKeychain?
        let status = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &created)
        guard status == errSecSuccess, let created else { throw KeychainSecretStore.error(status) }
        return created
    }

    @available(macOS, deprecated: 10.10)
    func delete(_ keychain: SecKeychain) {
        SecKeychainDelete(keychain)
    }
}
