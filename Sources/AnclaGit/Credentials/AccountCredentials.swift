import Foundation

/// The stored account of each host and the credential it gives, renewing GitHub App tokens shortly before they
/// expire. Requests that arrive while a renewal runs wait for it, so a refresh token is used once and the
/// renewed pair is stored once. One instance serves the whole app.
public actor AccountCredentials {
    /// A token that expires within this time is renewed before it is handed out.
    static let refreshMargin: TimeInterval = 5 * 60

    private let store: any SecretStore
    private let flow: GitHubDeviceFlow?
    private let now: @Sendable () -> Date
    private var refreshing: [String: Task<StoredAccount?, any Error>] = [:]
    /// Changes whenever an account is saved or removed, so a renewal that finishes afterwards does not overwrite it.
    private var generations: [String: Int] = [:]

    /// `flow` is nil when GitHub sign-in is unavailable; GitHub App accounts are then used until they expire.
    public init(store: any SecretStore, flow: GitHubDeviceFlow?, now: @Sendable @escaping () -> Date = Date.init) {
        self.store = store
        self.flow = flow
        self.now = now
    }

    /// The credential for `host`, renewed first when it expires within 5 minutes. Nil when none is stored.
    /// Throws `CredentialError.signInAgain` when the account can no longer be renewed (an account GitHub refused
    /// to renew is removed), and keychain or network errors as they come.
    public func credential(for host: String) async throws -> HTTPCredential? {
        let host = host.lowercased()
        if let running = refreshing[host] { return try await running.value?.credential }
        guard let account = try read(host) else { return nil }
        guard isDue(account) else { return account.credential }
        let task = Task { try await self.renew(account, host: host) }
        refreshing[host] = task
        return try await task.value?.credential
    }

    public func save(_ account: StoredAccount) async throws {
        var account = account
        account.host = account.host.lowercased()
        generations[account.host, default: 0] += 1
        try store.write(account.encoded(), account: account.host)
    }

    /// Removes the stored account. GitHub keeps the authorisation until the user revokes it there.
    public func signOut(host: String) async throws {
        let host = host.lowercased()
        generations[host, default: 0] += 1
        try store.delete(account: host)
    }

    /// The stored account, or nil when there is none or it cannot be read.
    public func account(for host: String) async -> StoredAccount? {
        (try? read(host.lowercased())) ?? nil
    }

    /// A synchronous lookup for `TransportContext.credentials`. It blocks the calling thread until the credential
    /// is ready, so it is called only from threads of its own (the git worker), never from a task.
    public nonisolated func blockingLookup() -> @Sendable (_ host: String) throws -> HTTPCredential? {
        { host in
            let box = LookupBox()
            let done = DispatchSemaphore(value: 0)
            Task {
                do {
                    box.set(.success(try await self.credential(for: host)))
                } catch {
                    box.set(.failure(error))
                }
                done.signal()
            }
            done.wait()
            return try box.get()
        }
    }

    private func read(_ host: String) throws -> StoredAccount? {
        guard let data = try store.read(account: host) else { return nil }
        return try StoredAccount(encoded: data)
    }

    private func isDue(_ account: StoredAccount) -> Bool {
        guard account.kind == .gitHubApp, let expiry = account.accessExpiry else { return false }
        return now() >= expiry.addingTimeInterval(-Self.refreshMargin)
    }

    /// Renews `account` and stores the result before returning it. A token that still works is kept when GitHub
    /// cannot be reached; if the account was saved or removed meanwhile, what is stored now wins.
    private func renew(_ account: StoredAccount, host: String) async throws -> StoredAccount? {
        defer { refreshing[host] = nil }
        let generation = generations[host, default: 0]
        let stillValid = account.accessExpiry.map { now() < $0 } ?? true
        guard let flow else {
            if stillValid { return account }
            throw CredentialError.signInAgain
        }
        do {
            let renewed = try await flow.refresh(account)
            guard generations[host, default: 0] == generation else { return try read(host) }
            try store.write(renewed.encoded(), account: host)
            return renewed
        } catch CredentialError.signInAgain {
            guard generations[host, default: 0] == generation else { return try read(host) }
            generations[host, default: 0] += 1
            try store.delete(account: host)
            throw CredentialError.signInAgain
        } catch let error as DeviceFlowError {
            guard generations[host, default: 0] == generation else { return try read(host) }
            if stillValid, error == .network { return account }
            throw error
        }
    }
}

private final class LookupBox: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Result<HTTPCredential?, any Error> = .success(nil)

    func set(_ value: Result<HTTPCredential?, any Error>) {
        lock.withLock { result = value }
    }

    func get() throws -> HTTPCredential? {
        try lock.withLock { result }.get()
    }
}
