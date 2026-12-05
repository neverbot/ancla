@testable import AnclaGit
import Foundation
import Testing

@Suite struct AccountCredentialsTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func gitHubAccount(expiresIn seconds: TimeInterval, refresh: String = "test-refresh-1") -> StoredAccount {
        StoredAccount(
            host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1",
            accessExpiry: start.addingTimeInterval(seconds), refreshToken: refresh,
            refreshExpiry: start.addingTimeInterval(1_000_000), login: "writer"
        )
    }

    private func credentials(_ store: any SecretStore, _ poster: FakePoster, _ clock: TestClock) -> AccountCredentials {
        let flow = GitHubDeviceFlow(clientID: "test-client", poster: poster, now: clock.now, sleep: clock.sleep)
        return AccountCredentials(store: store, flow: flow, now: clock.now)
    }

    @Test func noAccountMeansNoCredential() async throws {
        let clock = TestClock(start: start)
        let accounts = credentials(MemorySecretStore(), FakePoster([]), clock)
        let credential = try await accounts.credential(for: "github.com")
        #expect(credential == nil)
    }

    @Test func savesUnderTheLowercaseHost() async throws {
        let clock = TestClock(start: start)
        let store = MemorySecretStore()
        let accounts = credentials(store, FakePoster([]), clock)
        let token = StoredAccount(host: "Git.Example.invalid", kind: .token, username: "lorem", accessToken: "test-token-1")
        try await accounts.save(token)
        let credential = try await accounts.credential(for: "git.example.INVALID")
        #expect(credential?.secret == "test-token-1")
        #expect(credential?.username == "lorem")
        let stored = await accounts.account(for: "git.example.invalid")
        #expect(stored?.host == "git.example.invalid")
    }

    @Test func doesNotRefreshWithSixMinutesLeft() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([])
        let accounts = credentials(MemorySecretStore(), poster, clock)
        try await accounts.save(gitHubAccount(expiresIn: 6 * 60))
        let credential = try await accounts.credential(for: "github.com")
        #expect(credential?.secret == "test-access-1")
        #expect(poster.urls.isEmpty)
    }

    @Test func refreshesWithFourMinutesLeftAndSavesFirst() async throws {
        let clock = TestClock(start: start)
        let store = CountingStore()
        let poster = FakePoster([.json(GitHubScript.tokenURL, GitHubScript.token("test-access-2", refresh: "test-refresh-2"))])
        let accounts = credentials(store, poster, clock)
        try await accounts.save(gitHubAccount(expiresIn: 4 * 60))
        let credential = try await accounts.credential(for: "github.com")
        #expect(credential?.secret == "test-access-2")
        let stored = await accounts.account(for: "github.com")
        #expect(stored?.refreshToken == "test-refresh-2")
        #expect(stored?.login == "writer")
        #expect(store.writes == 2)
    }

    @Test func concurrentRequestsShareOneRefresh() async throws {
        let clock = TestClock(start: start)
        let store = CountingStore()
        let poster = FakePoster([.json(GitHubScript.tokenURL, GitHubScript.token("test-access-2", refresh: "test-refresh-2"))], hold: true)
        let accounts = credentials(store, poster, clock)
        try await accounts.save(gitHubAccount(expiresIn: 60))
        async let first = accounts.credential(for: "github.com")
        async let second = accounts.credential(for: "github.com")
        async let third = accounts.credential(for: "github.com")
        for _ in 0..<200 where poster.urls.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        try await Task.sleep(for: .milliseconds(50))
        poster.release()
        let secrets = try await [first, second, third].map { $0?.secret }
        #expect(secrets == ["test-access-2", "test-access-2", "test-access-2"])
        #expect(poster.urls.count == 1)
        #expect(store.writes == 2)
    }

    @Test func aBadRefreshTokenDeletesTheAccount() async throws {
        let clock = TestClock(start: start)
        let store = CountingStore()
        let poster = FakePoster([.json(GitHubScript.tokenURL, #"{"error":"bad_refresh_token"}"#)])
        let accounts = credentials(store, poster, clock)
        try await accounts.save(gitHubAccount(expiresIn: -10))
        await #expect(throws: CredentialError.signInAgain) { try await accounts.credential(for: "github.com") }
        let stored = await accounts.account(for: "github.com")
        #expect(stored == nil)
        #expect(store.deletes == 1)
    }

    @Test func aNetworkFailureKeepsATokenThatStillWorks() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.fail(GitHubScript.tokenURL, .network)])
        let accounts = credentials(MemorySecretStore(), poster, clock)
        try await accounts.save(gitHubAccount(expiresIn: 60))
        let credential = try await accounts.credential(for: "github.com")
        #expect(credential?.secret == "test-access-1")
        let stored = await accounts.account(for: "github.com")
        #expect(stored?.refreshToken == "test-refresh-1")
    }

    @Test func aNetworkFailureWithAnExpiredTokenIsReported() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.fail(GitHubScript.tokenURL, .network)])
        let accounts = credentials(MemorySecretStore(), poster, clock)
        try await accounts.save(gitHubAccount(expiresIn: -10))
        await #expect(throws: DeviceFlowError.network) { try await accounts.credential(for: "github.com") }
        let stored = await accounts.account(for: "github.com")
        #expect(stored?.refreshToken == "test-refresh-1")
    }

    @Test func withoutSignInAnExpiredAppTokenAsksToSignInAgain() async throws {
        let clock = TestClock(start: start)
        let store = MemorySecretStore()
        let accounts = AccountCredentials(store: store, flow: nil, now: clock.now)
        try await accounts.save(gitHubAccount(expiresIn: -10))
        await #expect(throws: CredentialError.signInAgain) { try await accounts.credential(for: "github.com") }
    }

    @Test func pastedTokensAreNeverRefreshed() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([])
        let accounts = credentials(MemorySecretStore(), poster, clock)
        let token = StoredAccount(host: "github.com", kind: .token, username: "x-access-token", accessToken: "test-token-1", accessExpiry: start)
        try await accounts.save(token)
        let credential = try await accounts.credential(for: "github.com")
        #expect(credential?.secret == "test-token-1")
        #expect(poster.urls.isEmpty)
    }

    @Test func aSignInDuringARefreshWins() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json(GitHubScript.tokenURL, GitHubScript.token("test-access-2", refresh: "test-refresh-2"))], hold: true)
        let accounts = credentials(MemorySecretStore(), poster, clock)
        try await accounts.save(gitHubAccount(expiresIn: 60))
        async let refreshed = accounts.credential(for: "github.com")
        for _ in 0..<200 where poster.urls.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }
        var newer = gitHubAccount(expiresIn: 8 * 3600, refresh: "test-refresh-9")
        newer.accessToken = "test-access-9"
        try await accounts.save(newer)
        poster.release()
        let credential = try await refreshed
        #expect(credential?.secret == "test-access-9")
        let stored = await accounts.account(for: "github.com")
        #expect(stored?.refreshToken == "test-refresh-9")
    }

    @Test func signOutRemovesTheAccount() async throws {
        let clock = TestClock(start: start)
        let accounts = credentials(MemorySecretStore(), FakePoster([]), clock)
        try await accounts.save(gitHubAccount(expiresIn: 3600))
        try await accounts.signOut(host: "GitHub.com")
        let credential = try await accounts.credential(for: "github.com")
        #expect(credential == nil)
    }

    @Test func aBlockingLookupWorksFromAPlainThread() async throws {
        let clock = TestClock(start: start)
        let accounts = credentials(MemorySecretStore(), FakePoster([]), clock)
        try await accounts.save(gitHubAccount(expiresIn: 3600))
        let lookup = accounts.blockingLookup()
        let secret: String? = try await withCheckedThrowingContinuation { continuation in
            Thread {
                do { continuation.resume(returning: try lookup("github.com")?.secret) } catch { continuation.resume(throwing: error) }
            }.start()
        }
        #expect(secret == "test-access-1")
    }
}

@Suite struct URLSessionFormPosterTests {
    private func poster(_ host: String, _ handler: @escaping @Sendable (URLRequest) -> (Int, [String: String], Data)) -> URLSessionFormPoster {
        GitHubStubProtocol.register(host: host, handler)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [GitHubStubProtocol.self]
        return URLSessionFormPoster(configuration: configuration)
    }

    @Test func postsAnEncodedFormAskingForJSON() async throws {
        let host = "stub-\(UUID().uuidString.lowercased()).example.invalid"
        let seen = StubRecorder()
        let poster = poster(host) { request in
            seen.record(request)
            return (200, ["Content-Type": "application/json"], Data(#"{"ok":true}"#.utf8))
        }
        let (status, data) = try await poster.post(URL(string: "https://\(host)/login/device/code")!, form: ["client_id": "test-client", "scope": "a b&c"])
        #expect(status == 200)
        #expect(data == Data(#"{"ok":true}"#.utf8))
        let request = try #require(seen.requests.first)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/json")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(seen.bodies.first == "client_id=test-client&scope=a%20b%26c")
    }

    @Test func getsWithABearerToken() async throws {
        let host = "stub-\(UUID().uuidString.lowercased()).example.invalid"
        let seen = StubRecorder()
        let poster = poster(host) { request in
            seen.record(request)
            return (200, [:], Data("{}".utf8))
        }
        _ = try await poster.get(URL(string: "https://\(host)/user")!, bearer: "test-access-1")
        let request = try #require(seen.requests.first)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-access-1")
        #expect(request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json")
    }

    @Test func redirectsAreNotFollowed() async throws {
        let host = "stub-\(UUID().uuidString.lowercased()).example.invalid"
        let other = "stub-\(UUID().uuidString.lowercased()).example.invalid"
        let elsewhere = StubRecorder()
        GitHubStubProtocol.register(host: other) { request in
            elsewhere.record(request)
            return (200, [:], Data())
        }
        let poster = poster(host) { _ in (302, ["Location": "https://\(other)/user"], Data()) }
        let (status, _) = try await poster.get(URL(string: "https://\(host)/user")!, bearer: "test-access-1")
        #expect(status == 302)
        #expect(elsewhere.requests.isEmpty)
    }

    @Test func plainHTTPIsRefused() async {
        let poster = URLSessionFormPoster()
        await #expect(throws: DeviceFlowError.self) {
            try await poster.post(URL(string: "http://github.example.invalid/login/device/code")!, form: [:])
        }
    }

    @Test func oversizedAnswersAreRefused() async {
        let host = "stub-\(UUID().uuidString.lowercased()).example.invalid"
        let poster = poster(host) { _ in (200, [:], Data(count: URLSessionFormPoster.responseLimit + 1)) }
        await #expect(throws: DeviceFlowError.self) { try await poster.get(URL(string: "https://\(host)/user")!, bearer: "test-access-1") }
    }
}

/// Records the requests a stub saw, with their bodies.
final class StubRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var seen: [URLRequest] = []
    private var seenBodies: [String] = []

    var requests: [URLRequest] { lock.withLock { seen } }
    var bodies: [String] { lock.withLock { seenBodies } }

    func record(_ request: URLRequest) {
        let body = GitHubStubProtocol.body(of: request)
        lock.withLock {
            seen.append(request)
            seenBodies.append(String(decoding: body, as: UTF8.self))
        }
    }
}

/// Answers requests for registered hosts with a handler, in process.
final class GitHubStubProtocol: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) -> (Int, [String: String], Data)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var handlers: [String: Handler] = [:]

    static func register(host: String, _ handler: @escaping Handler) {
        lock.withLock { handlers[host] = handler }
    }

    private static func handler(for host: String?) -> Handler? {
        guard let host else { return nil }
        return lock.withLock { handlers[host] }
    }

    override class func canInit(with request: URLRequest) -> Bool { handler(for: request.url?.host) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, let handler = Self.handler(for: url.host) else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotFindHost))
            return
        }
        let (status, headers, body) = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        if (300..<400).contains(status), let location = headers["Location"], let target = URL(string: location) {
            var next = URLRequest(url: target)
            next.httpMethod = request.httpMethod
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
