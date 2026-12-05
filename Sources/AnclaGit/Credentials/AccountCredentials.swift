import Foundation

/// A credential and, when a renewed account could not be stored, the store's error.
public struct CredentialLookup: Sendable {
    public var credential: HTTPCredential?
    /// Set when GitHub renewed the account but the store refused to keep it. The credential still works; the
    /// renewed account lives in memory until the store accepts it (each lookup tries again), and is lost if the
    /// app quits first, after which the user signs in again.
    public var storeError: CredentialError?
}

/// The stored account of each host and the credential it gives, renewing GitHub App tokens shortly before they
/// expire. Requests that arrive while a renewal runs wait for it, so a refresh token is used once and the
/// renewed pair is stored once. One instance serves the whole app.
public actor AccountCredentials {
    /// A token that expires within this time is renewed before it is handed out.
    static let refreshMargin: TimeInterval = 5 * 60
    /// After a renewal fails while the token still works, the next attempt waits this long.
    static let retryDelay: TimeInterval = 60

    private let store: any SecretStore
    private let flow: GitHubDeviceFlow?
    private let now: @Sendable () -> Date
    private var refreshing: [String: Task<CredentialLookup, any Error>] = [:]
    /// Changes whenever an account is saved or removed, so a renewal that finishes afterwards does not overwrite it.
    private var generations: [String: Int] = [:]
    /// When renewal may be tried again after a failure, per host.
    private var retryAfter: [String: Date] = [:]
    /// Renewed accounts the store refused to keep. Never written anywhere but the store.
    private var unsaved: [String: StoredAccount] = [:]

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
        try await lookup(for: host).credential
    }

    /// Like `credential(for:)`, also reporting a renewed account the store could not keep.
    public func lookup(for host: String) async throws -> CredentialLookup {
        let host = host.lowercased()
        if let running = refreshing[host] { return try await running.value }
        let (stored, storeError) = try current(host)
        guard let account = stored else { return CredentialLookup(credential: nil, storeError: storeError) }
        guard isDue(account) else { return CredentialLookup(credential: account.credential, storeError: storeError) }
        if let retry = retryAfter[host], now() < retry, isValid(account) {
            return CredentialLookup(credential: account.credential, storeError: storeError)
        }
        let task = Task { try await self.renew(account, host: host) }
        refreshing[host] = task
        return try await task.value
    }

    public func save(_ account: StoredAccount) async throws {
        var account = account
        account.host = account.host.lowercased()
        forget(account.host)
        try store.write(account.encoded(), account: account.host)
    }

    /// Removes the stored account. GitHub keeps the authorisation until the user revokes it there.
    public func signOut(host: String) async throws {
        let host = host.lowercased()
        forget(host)
        try store.delete(account: host)
    }

    /// The account in use, or nil when there is none or it cannot be read.
    public func account(for host: String) async -> StoredAccount? {
        let host = host.lowercased()
        if let pending = unsaved[host] { return pending }
        return (try? read(host)) ?? nil
    }

    /// The account in use, or nil when there is none. Unlike `account(for:)`, a store that cannot be read (a
    /// locked keychain, a refused prompt) throws its error, so the user can be told why.
    public func storedAccount(for host: String) async throws -> StoredAccount? {
        let host = host.lowercased()
        if let pending = unsaved[host] { return pending }
        return try read(host)
    }

    /// The identity the GitHub account signed in for `host` suggests for commits: its name (or login) and its
    /// noreply address. The login is kept with the account. Nil for pasted tokens, without sign-in, or when GitHub
    /// cannot be asked.
    public func suggestedIdentity(for host: String) async -> GitIdentity? {
        let host = host.lowercased()
        guard let flow, let account = await account(for: host), account.kind == .gitHubApp,
              let (filled, identity) = try? await flow.profile(account)
        else { return nil }
        if filled.login != account.login, (try? read(host))?.accessToken == account.accessToken {
            _ = keep(filled, host: host)
        }
        return identity
    }

    /// The problem a sync on `remote` reported, made precise: on github.com, a repository the signed-in account
    /// cannot reach (refused or not found) becomes `.notInstalled` when the app is not installed on it. A
    /// repository renamed on GitHub also reads as not installed under its old name. Any other problem, a pasted
    /// token, or a question GitHub does not answer leaves `problem` as it is.
    public func diagnose(_ problem: SyncProblem, remote: URL?) async -> SyncProblem {
        let host: String
        switch problem {
        case .repositoryNotFound(let found), .needsCredential(let found): host = found
        default: return problem
        }
        guard let flow, let remote, let repository = GitHubRepository(remote: remote),
              let account = await account(for: host), account.kind == .gitHubApp, account.host == "github.com",
              let access = try? await flow.access(account, to: repository), access == .notInstalled
        else { return problem }
        return .notInstalled(host: host)
    }

    /// A synchronous lookup for `TransportContext.credentials`. It blocks the calling thread until the credential
    /// is ready, so it is called only from `GitWorker`'s thread; from any other thread, a task above all, it can
    /// stall the threads Swift concurrency runs on.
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

    private func forget(_ host: String) {
        generations[host, default: 0] += 1
        retryAfter[host] = nil
        unsaved[host] = nil
    }

    private func read(_ host: String) throws -> StoredAccount? {
        guard let data = try store.read(account: host) else { return nil }
        return try StoredAccount(encoded: data)
    }

    /// The account in use: a renewed one waiting for the store (stored now if the store accepts it), otherwise
    /// the stored one.
    private func current(_ host: String) throws -> (StoredAccount?, CredentialError?) {
        guard let pending = unsaved[host] else { return (try read(host), nil) }
        if let error = keep(pending, host: host) { return (pending, error) }
        unsaved[host] = nil
        return (pending, nil)
    }

    /// Writes `account`, trying a second time when the first fails. Returns the store's error, if any.
    private func keep(_ account: StoredAccount, host: String) -> CredentialError? {
        guard let data = try? account.encoded() else { return .unreadableAccount }
        var failure: CredentialError?
        for _ in 0..<2 {
            do {
                try store.write(data, account: host)
                return nil
            } catch {
                failure = error as? CredentialError ?? .keychain(-1)
            }
        }
        return failure
    }

    private func isDue(_ account: StoredAccount) -> Bool {
        guard account.kind == .gitHubApp, let expiry = account.accessExpiry else { return false }
        return now() >= expiry.addingTimeInterval(-Self.refreshMargin)
    }

    private func isValid(_ account: StoredAccount) -> Bool {
        account.accessExpiry.map { now() < $0 } ?? true
    }

    /// Renews `account` and stores the result before returning it. A token that still works is kept when the
    /// renewal fails for any reason but an unknown client ID, and the next attempt waits `retryDelay`. If the
    /// account was saved or removed meanwhile, what is stored now wins.
    private func renew(_ account: StoredAccount, host: String) async throws -> CredentialLookup {
        defer { refreshing[host] = nil }
        let generation = generations[host, default: 0]
        let stillValid = isValid(account)
        func storedNow() throws -> CredentialLookup {
            let (stored, error) = try current(host)
            return CredentialLookup(credential: stored?.credential, storeError: error)
        }
        guard let flow else {
            if stillValid { return CredentialLookup(credential: account.credential, storeError: nil) }
            throw CredentialError.signInAgain
        }
        do {
            let renewed = try await flow.refresh(account)
            guard generations[host, default: 0] == generation else { return try storedNow() }
            retryAfter[host] = nil
            let error = keep(renewed, host: host)
            unsaved[host] = error == nil ? nil : renewed
            return CredentialLookup(credential: renewed.credential, storeError: error)
        } catch CredentialError.signInAgain {
            guard generations[host, default: 0] == generation else { return try storedNow() }
            forget(host)
            try store.delete(account: host)
            throw CredentialError.signInAgain
        } catch let error as DeviceFlowError {
            guard generations[host, default: 0] == generation else { return try storedNow() }
            guard stillValid, error != .badClientID else { throw error }
            retryAfter[host] = now().addingTimeInterval(Self.retryDelay)
            return CredentialLookup(credential: account.credential, storeError: nil)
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
