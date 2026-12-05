@testable import AnclaGit
import Foundation

/// A clock tests move by hand: `sleep` advances it at once and records how long it was asked to wait.
final class TestClock: @unchecked Sendable {
    let start: Date
    private let lock = NSLock()
    private var current: Date
    private var recorded: [Duration] = []

    init(start: Date) {
        self.start = start
        current = start
    }

    var now: @Sendable () -> Date {
        { [self] in lock.withLock { current } }
    }

    var sleep: @Sendable (Duration) async throws -> Void {
        { [self] duration in
            lock.withLock {
                recorded.append(duration)
                current = current.addingTimeInterval(TimeInterval(duration.components.seconds))
            }
        }
    }

    var sleeps: [Duration] { lock.withLock { recorded } }

    func advance(by seconds: TimeInterval) {
        lock.withLock { current = current.addingTimeInterval(seconds) }
    }
}

/// A GitHub that answers from a script: each call takes the first unused answer for its address.
final class FakePoster: FormPoster, @unchecked Sendable {
    struct Answer: Sendable {
        let url: String
        let status: Int
        let body: String
        let failure: DeviceFlowError?

        static func json(_ url: String, _ body: String, status: Int = 200) -> Answer {
            Answer(url: url, status: status, body: body, failure: nil)
        }

        static func fail(_ url: String, _ error: DeviceFlowError) -> Answer {
            Answer(url: url, status: 0, body: "", failure: error)
        }
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var recordedForms: [[String: String]] = []
    private var recordedURLs: [String] = []
    private var recordedBearers: [String] = []
    private var held = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ answers: [Answer], hold: Bool = false) {
        self.answers = answers
        held = hold
    }

    var forms: [[String: String]] { lock.withLock { recordedForms } }
    var urls: [String] { lock.withLock { recordedURLs } }
    var bearers: [String] { lock.withLock { recordedBearers } }
    var unused: Int { lock.withLock { answers.count } }

    /// Lets every call made while the poster was holding go on.
    func release() {
        let continuations = lock.withLock {
            held = false
            defer { waiting = [] }
            return waiting
        }
        for continuation in continuations { continuation.resume() }
    }

    func post(_ url: URL, form: [String: String]) async throws -> (Int, Data) {
        lock.withLock {
            recordedForms.append(form)
            recordedURLs.append(url.absoluteString)
        }
        return try await answer(url)
    }

    func get(_ url: URL, bearer: String) async throws -> (Int, Data) {
        lock.withLock {
            recordedBearers.append(bearer)
            recordedURLs.append(url.absoluteString)
        }
        return try await answer(url)
    }

    private func answer(_ url: URL) async throws -> (Int, Data) {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let resumeNow = lock.withLock {
                if held { waiting.append(continuation) }
                return !held
            }
            if resumeNow { continuation.resume() }
        }
        let next: Answer? = lock.withLock {
            guard let index = answers.firstIndex(where: { $0.url == url.absoluteString }) else { return nil }
            return answers.remove(at: index)
        }
        guard let next else { throw DeviceFlowError.unexpected("No scripted answer.") }
        if let failure = next.failure { throw failure }
        return (next.status, Data(next.body.utf8))
    }
}

/// A memory store that counts its writes and deletions.
final class CountingStore: SecretStore, @unchecked Sendable {
    private let inner = MemorySecretStore()
    private let lock = NSLock()
    private var writeCount = 0
    private var deleteCount = 0

    var writes: Int { lock.withLock { writeCount } }
    var deletes: Int { lock.withLock { deleteCount } }

    func read(account: String) throws -> Data? { try inner.read(account: account) }

    func write(_ data: Data, account: String) throws {
        lock.withLock { writeCount += 1 }
        try inner.write(data, account: account)
    }

    func delete(account: String) throws {
        lock.withLock { deleteCount += 1 }
        try inner.delete(account: account)
    }
}

/// A memory store whose next `failures` writes fail as a locked keychain would.
final class FailingStore: SecretStore, @unchecked Sendable {
    private let inner = MemorySecretStore()
    private let lock = NSLock()
    private var remaining: Int

    init(failures: Int) { remaining = failures }

    var failures: Int {
        get { lock.withLock { remaining } }
        set { lock.withLock { remaining = newValue } }
    }

    func read(account: String) throws -> Data? { try inner.read(account: account) }

    func write(_ data: Data, account: String) throws {
        let fail = lock.withLock {
            defer { remaining = max(remaining - 1, 0) }
            return remaining > 0
        }
        if fail { throw CredentialError.keychainLocked }
        try inner.write(data, account: account)
    }

    func delete(account: String) throws { try inner.delete(account: account) }
}

enum GitHubScript {
    static let deviceCodeURL = "https://github.com/login/device/code"
    static let tokenURL = "https://github.com/login/oauth/access_token"
    static let deviceCode =
        #"{"device_code":"test-device-1","user_code":"ABCD-EFGH","verification_uri":"https://github.com/login/device","expires_in":900,"interval":5}"#

    static func token(_ access: String, refresh: String) -> String {
        #"{"access_token":""# + access + #"","expires_in":28800,"refresh_token":""# + refresh
            + #"","refresh_token_expires_in":15897600,"token_type":"bearer","scope":""}"#
    }
}
