import Foundation

/// Why a stored credential could not be read or written.
public enum CredentialError: Error, Equatable, Sendable {
    /// The user refused the system's request to use the stored credential.
    case keychainDenied
    /// The keychain is locked and cannot ask the user now. Try again later; the stored credential is still there.
    case keychainLocked
    /// The keychain failed with this status.
    case keychain(Int32)
    /// A stored account is not in the expected format.
    case unreadableAccount
    /// The account can no longer be renewed; the user signs in again.
    case signInAgain
}

/// A place for secrets, one value per account name.
public protocol SecretStore: Sendable {
    /// The value stored for `account`, or nil when there is none.
    func read(account: String) throws -> Data?
    /// Stores `data` for `account`, replacing any earlier value.
    func write(_ data: Data, account: String) throws
    /// Removes the value for `account`; removing a missing value succeeds.
    func delete(account: String) throws
}

/// A secret store that lives only as long as the process.
public final class MemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    public init() {}

    public func read(account: String) throws -> Data? {
        lock.withLock { values[account] }
    }

    public func write(_ data: Data, account: String) throws {
        lock.withLock { values[account] = data }
    }

    public func delete(account: String) throws {
        _ = lock.withLock { values.removeValue(forKey: account) }
    }
}
