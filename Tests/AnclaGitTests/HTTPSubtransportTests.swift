@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

/// A bare repository served over HTTPS by an in-process `HTTPBackend`, and two clones: `a` reaches it through the
/// HTTPS address, `b` through its path (another device pushing).
final class HTTPRemote {
    let scratch: Scratch
    let backend: HTTPBackend
    let client: URLSessionSmartHTTPClient

    var bare: URL { scratch.path("served/remote.git") }
    var a: URL { scratch.path("a") }
    var b: URL { scratch.path("b") }
    var address: String { "https://\(backend.host)/remote.git" }

    init(host: String? = nil, timeout: TimeInterval = 10) throws {
        scratch = try Scratch()
        backend = HTTPBackend(root: scratch.path("served"), host: host)
        client = HTTPBackend.client(timeout: timeout)
        try Fixture.initRepository(at: bare, bare: true)
        try Fixture.commitTree(Fixture.initialFiles, in: bare)
        try Fixture.clone(bare, to: a)
        try Fixture.clone(bare, to: b)
        try setOrigin(of: a, to: address)
    }

    deinit { backend.stop() }

    func setOrigin(of root: URL, to address: String) throws {
        try Fixture.withRepository(root) { repo -> Void in
            try GitError.call { git_remote_set_url(repo, "origin", address) }
        }
    }

    func context(_ credential: HTTPCredential? = nil, cancellation: CancellationFlag = CancellationFlag()) -> TransportContext {
        guard let credential else { return TransportContext(client: client, cancellation: cancellation) }
        return TransportContext(client: client, credential: credential, for: backend.host, cancellation: cancellation)
    }

    /// Commits a change to `alpha.md` in `b` and pushes it by path.
    func moveRemote(_ text: String = "Lorem notes, from elsewhere.\n") throws {
        try Fixture.write(text, "alpha.md", in: b)
        try Fixture.commitAndPush(in: b)
    }

    func fetchA(_ context: TransportContext) throws {
        let repository = try #require(try GitRepository.open(a))
        try repository.fetch(try #require(try repository.remoteInfo()), context: context)
    }

    func trackedHead(in root: URL) throws -> String {
        try Fixture.withRepository(root) { repo in
            var id = git_oid()
            try GitError.call { git_reference_name_to_id(&id, repo, "refs/remotes/origin/main") }
            return Fixture.hex(id)
        }
    }

    func paths(_ method: String, host: String? = nil) -> [String] {
        backend.recorded.filter { $0.method == method && (host == nil || $0.host == host) }.map(\.path)
    }
}

private let secret = "test-token-1"
private let goodCredential = HTTPCredential(username: "test", secret: secret)

@Suite(.enabled(if: HTTPBackend.gitAvailable)) struct HTTPSubtransportTests {
    @Test func theOperationsTransportIsUsedAndTheRegisteredOneRefusesWithoutIt() throws {
        let remote = try HTTPRemote()
        let message = try Fixture.withRepository(remote.a) { repo -> String in
            var handle: OpaquePointer?
            try GitError.call { git_remote_lookup(&handle, repo, "origin") }
            defer { git_remote_free(handle) }
            var options = git_fetch_options()
            try GitError.call { git_fetch_options_init(&options, UInt32(GIT_FETCH_OPTIONS_VERSION)) }
            let error = #expect(throws: GitError.self) {
                try GitError.call { git_remote_fetch(handle, nil, &options, nil) }
            }
            return error?.message ?? ""
        }
        #expect(message == GitRuntime.refusedTransportMessage)
        let before = remote.backend.recorded.count
        #expect(before == 0)

        try remote.fetchA(remote.context())
        let gets = remote.paths("GET")
        #expect(gets == ["/remote.git/info/refs"])
        let query = remote.backend.recorded.first?.query
        #expect(query == "service=git-upload-pack")
    }

    @Test func cloneGivesTheRemotesFiles() throws {
        let remote = try HTTPRemote()
        let destination = remote.scratch.path("c")
        let repository = try GitRepository.clone(from: remote.address, to: destination, context: remote.context())
        let head = try Fixture.headCommit(in: destination)
        let remoteHead = try Fixture.headCommit(in: remote.bare)
        #expect(head == remoteHead)
        #expect(try Fixture.read("alpha.md", in: destination) == "Lorem notes.\n")
        #expect(try Fixture.read("beta.md", in: destination) == "Ipsum notes.\n")
        let symlinks = try repository.configBool("core.symlinks")
        #expect(symlinks == false)
        let status = try repository.status()
        #expect(status.changes.isEmpty)
    }

    @Test func cloneWritesLinksAsPlainFiles() throws {
        let remote = try HTTPRemote()
        try Fixture.commitTree(["alpha.md": .file("Lorem notes.\n"), "link": .link("/etc/hosts")], in: remote.bare)
        let destination = remote.scratch.path("c")
        _ = try GitRepository.clone(from: remote.address, to: destination, context: remote.context())
        var info = stat()
        #expect(lstat(destination.appendingPathComponent("link").path, &info) == 0)
        let isRegular = info.st_mode & S_IFMT == S_IFREG
        #expect(isRegular)
    }

    @Test func fetchBringsTheRemotesCommitsAndIntegrateFastForwards() throws {
        let remote = try HTTPRemote()
        try remote.moveRemote()
        let repository = try #require(try GitRepository.open(remote.a))
        let info = try #require(try repository.remoteInfo())
        try repository.fetch(info, context: remote.context())
        let behind = try repository.status().behind
        #expect(behind == 1)
        let result = try repository.integrate(info, identity: Fixture.author, date: Fixture.date)
        #expect(result == .fastForwarded(changed: ["alpha.md"]))
        #expect(try Fixture.read("alpha.md", in: remote.a) == "Lorem notes, from elsewhere.\n")
        let posts = remote.paths("POST")
        #expect(posts == ["/remote.git/git-upload-pack"])
    }

    @Test func pushMovesTheRemoteBranch() throws {
        let remote = try HTTPRemote()
        try Fixture.write("Lorem notes, pushed over HTTPS.\n", "alpha.md", in: remote.a)
        try Fixture.commitAll(in: remote.a)
        let repository = try #require(try GitRepository.open(remote.a))
        try repository.push(try #require(try repository.remoteInfo()), context: remote.context())
        let local = try Fixture.headCommit(in: remote.a)
        let served = try Fixture.headCommit(in: remote.bare)
        #expect(local == served)
        let gets = remote.paths("GET")
        #expect(gets == ["/remote.git/info/refs"])
        let query = remote.backend.recorded.first?.query
        #expect(query == "service=git-receive-pack")
    }

    @Test func aLargePushArrivesAsOneRequest() throws {
        let remote = try HTTPRemote()
        var generator = SystemRandomNumberGenerator()
        for name in ["one.png", "two.png", "three.png"] {
            let bytes = (0..<1_000_000).map { _ in UInt8.random(in: 0...255, using: &generator) }
            try Data(bytes).write(to: remote.a.appendingPathComponent(name))
        }
        try Fixture.commitAll(in: remote.a)
        let repository = try #require(try GitRepository.open(remote.a))
        try repository.push(try #require(try repository.remoteInfo()), context: remote.context())
        let posts = remote.backend.recorded.filter { $0.method == "POST" }
        #expect(posts.count == 1)
        let length = posts.first?.bodyLength ?? 0
        #expect(length > 3_000_000)
        let local = try Fixture.headCommit(in: remote.a)
        let served = try Fixture.headCommit(in: remote.bare)
        #expect(local == served)
    }

    @Test func aSignInIsSentToTheRemotesHostOnly() throws {
        let remote = try HTTPRemote()
        remote.backend.requiredAuthorization = goodCredential.basicAuthorization
        let asked = Collected<String>()

        let missing = #expect(throws: GitError.self) { try remote.fetchA(remote.context()) }
        #expect(missing?.kind == .authentication)

        let wrong = #expect(throws: GitError.self) {
            try remote.fetchA(remote.context(HTTPCredential(username: "test", secret: "test-token-2")))
        }
        #expect(wrong?.kind == .authentication)
        let wrongMessage = wrong?.message ?? ""
        let leaked = wrongMessage.contains("test-token-2")
        #expect(!leaked)

        try remote.moveRemote()
        let context = TransportContext(client: remote.client, credentials: { host in
            asked.append(host)
            return goodCredential
        })
        try remote.fetchA(context)
        #expect(asked.values == [remote.backend.host])
        let authorized = remote.backend.recorded.suffix(2).map(\.authorization)
        #expect(authorized == [goodCredential.basicAuthorization, goodCredential.basicAuthorization])
    }

    @Test func userInformationInTheAddressIsNeverSent() throws {
        let remote = try HTTPRemote()
        let upper = remote.backend.host.uppercased()
        try remote.setOrigin(of: remote.a, to: "https://writer:\(secret)@\(upper)/remote.git")
        let asked = Collected<String>()
        let context = TransportContext(client: remote.client, credentials: { host in
            asked.append(host)
            return nil
        })
        try remote.fetchA(context)
        let authorizations = remote.backend.recorded.compactMap(\.authorization)
        #expect(authorizations.isEmpty)
        #expect(asked.values == [remote.backend.host])
    }

    @Test func aRedirectOnTheSameHostMovesTheServiceRequests() throws {
        let remote = try HTTPRemote()
        try remote.moveRemote()
        remote.backend.redirects = ["/remote.git/info/refs": "https://\(remote.backend.host)/moved/remote.git/info/refs?service=git-upload-pack"]
        try remote.fetchA(remote.context(goodCredential))
        let gets = remote.paths("GET")
        #expect(gets == ["/remote.git/info/refs", "/moved/remote.git/info/refs"])
        let posts = remote.paths("POST")
        #expect(posts == ["/moved/remote.git/git-upload-pack"])
        let authorizations = remote.backend.recorded.map(\.authorization)
        let expected: [String?] = Array(repeating: goodCredential.basicAuthorization, count: 3)
        #expect(authorizations == expected)
    }

    @Test func aRedirectToPlainHTTPIsRefused() throws {
        let remote = try HTTPRemote()
        remote.backend.redirects = ["/remote.git/info/refs": "http://\(remote.backend.host)/moved/remote.git/info/refs?service=git-upload-pack"]
        let error = #expect(throws: GitError.self) { try remote.fetchA(remote.context(goodCredential)) }
        #expect(error?.kind == .network)
        let count = remote.backend.recorded.count
        #expect(count == 1)
    }

    @Test func aRedirectToAnotherHostIsRefused() throws {
        let remote = try HTTPRemote()
        let other = remote.backend.otherHost
        remote.backend.redirects = ["/remote.git/info/refs": "https://\(other)/remote.git/info/refs?service=git-upload-pack"]
        let error = #expect(throws: GitError.self) { try remote.fetchA(remote.context(goodCredential)) }
        #expect(error?.kind == .network)
        let atOther = remote.backend.recorded.filter { $0.host == other }
        #expect(atOther.isEmpty)
        let message = error?.message ?? ""
        let leaked = message.contains(secret)
        #expect(!leaked)
    }

    /// The case behind CVE-2026-53586 in the library's own transport: a redirect to another host must not carry
    /// the credential, nor may the requests that follow it.
    @Test func aRedirectWithinGitHubDropsTheCredential() throws {
        let remote = try HTTPRemote(host: "github.com")
        try remote.moveRemote()
        remote.backend.redirects = ["/remote.git/info/refs": "https://mirror.github.com/remote.git/info/refs?service=git-upload-pack"]
        let mirror = HTTPBackend(root: remote.backend.root, host: "mirror.github.com")
        defer { mirror.stop() }
        try remote.fetchA(remote.context(goodCredential))
        let first = remote.backend.recorded.map(\.authorization)
        #expect(first == [goodCredential.basicAuthorization])
        let atMirror = mirror.recorded
        let mirrorPaths = atMirror.map(\.path)
        #expect(mirrorPaths == ["/remote.git/info/refs", "/remote.git/git-upload-pack"])
        let carried = atMirror.compactMap(\.authorization)
        #expect(carried.isEmpty)
    }

    @Test func anAddressThatIsNotAGitServerIsNamed() throws {
        let remote = try HTTPRemote()
        remote.backend.contentTypeOverride = "text/plain"
        let error = #expect(throws: GitError.self) { try remote.fetchA(remote.context()) }
        #expect(error?.message == "This address does not answer as a git repository.")
    }

    @Test func aMissingRepositoryIsNotFound() throws {
        let remote = try HTTPRemote()
        try remote.setOrigin(of: remote.a, to: "https://\(remote.backend.host)/missing.git")
        let error = #expect(throws: GitError.self) { try remote.fetchA(remote.context()) }
        #expect(error?.kind == .notFound)
    }

    @Test func aCutAnswerLeavesTheRepositoryAsItWas() throws {
        let remote = try HTTPRemote()
        try remote.moveRemote()
        let before = try remote.trackedHead(in: remote.a)
        remote.backend.failAfterBytes = 100
        let error = #expect(throws: GitError.self) { try remote.fetchA(remote.context()) }
        #expect(error?.kind == .network)
        let after = try remote.trackedHead(in: remote.a)
        #expect(after == before)
    }

    @Test func cancellingDuringTheTransferStopsWithinASecond() throws {
        let remote = try HTTPRemote()
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<2_000_000).map { _ in UInt8.random(in: 0...255, using: &generator) }
        try Data(bytes).write(to: remote.b.appendingPathComponent("large.png"))
        try Fixture.commitAndPush(in: remote.b)
        remote.backend.throttle = (16 * 1024, 0.02)
        let flag = CancellationFlag()
        let cancelledAt = Collected<Date>()
        remote.backend.onPackStart = {
            Thread.detachNewThread {
                Thread.sleep(forTimeInterval: 0.1)
                cancelledAt.append(Date())
                flag.cancel()
            }
        }
        let error = #expect(throws: GitError.self) { try remote.fetchA(remote.context(cancellation: flag)) }
        let stopped = Date()
        #expect(error?.kind == .cancelled)
        let start = try #require(cancelledAt.values.first)
        let elapsed = stopped.timeIntervalSince(start)
        #expect(elapsed < 1)
        let behind = try #require(try GitRepository.open(remote.a)).status().behind
        #expect(behind == 0)
    }

    @Test func anSSHRemoteNeverReachesTheClient() throws {
        let remote = try HTTPRemote()
        try remote.setOrigin(of: remote.a, to: "git@\(remote.backend.host):remote.git")
        let client = RefusingClient()
        let repository = try #require(try GitRepository.open(remote.a))
        let error = #expect(throws: GitError.self) {
            try repository.fetch(try #require(try repository.remoteInfo()), context: TransportContext(client: client))
        }
        #expect(error?.kind == .unsupportedRemote)
        #expect(client.calls == 0)
        let recorded = remote.backend.recorded.count
        #expect(recorded == 0)
    }

    @Test func aTransportFailureIsReportedAsItself() throws {
        let remote = try HTTPRemote()
        let repository = try #require(try GitRepository.open(remote.a))
        let context = TransportContext(client: remote.client, credentials: { _ in
            throw GitError(kind: .authentication, message: "No credential for this host.")
        })
        let error = #expect(throws: GitError.self) {
            try repository.fetch(try #require(try repository.remoteInfo()), context: context)
        }
        #expect(error == GitError(kind: .authentication, message: "No credential for this host."))
    }

    @Test func syncRetriesOnceWhenTheServerSaysFetchFirst() throws {
        let remote = try HTTPRemote()
        try Fixture.write("Lorem notes, saved.\n", "alpha.md", in: remote.a)
        remote.backend.receivePackRefusals = ["fetch first"]
        let repository = try #require(try GitRepository.open(remote.a))
        let client = remote.client
        let report = try SyncEngine.run(
            SyncRequest(commitMessage: "Update alpha.md", identity: Fixture.author, push: true), in: repository,
            context: { TransportContext(client: client) }
        )
        #expect(report.pushed)
        let pushes = remote.paths("POST").filter { $0.hasSuffix("/git-receive-pack") }
        #expect(pushes.count == 2)
        let local = try Fixture.headCommit(in: remote.a)
        let served = try Fixture.headCommit(in: remote.bare)
        #expect(local == served)
    }

    @Test func syncReportsAHookRefusalWithoutRetrying() throws {
        let remote = try HTTPRemote()
        try Fixture.write("Lorem notes, saved.\n", "alpha.md", in: remote.a)
        remote.backend.receivePackRefusals = ["pre-receive hook declined"]
        let repository = try #require(try GitRepository.open(remote.a))
        let client = remote.client
        let error = #expect(throws: GitError.self) {
            try SyncEngine.run(
                SyncRequest(commitMessage: "Update alpha.md", identity: Fixture.author, push: true), in: repository,
                context: { TransportContext(client: client) }
            )
        }
        #expect(error?.kind == .other(GIT_ERROR.rawValue))
        let message = error?.message ?? ""
        let named = message.contains("pre-receive hook declined")
        #expect(named)
        let pushes = remote.paths("POST").filter { $0.hasSuffix("/git-receive-pack") }
        #expect(pushes.count == 1)
        let ahead = try repository.status().ahead
        #expect(ahead == 1)
    }
}

/// Canned answers only, so the transport is covered where `/usr/bin/git` is missing.
@Suite struct HTTPSubtransportScriptedTests {
    /// The advertisement of a repository without commits.
    static let emptyAdvertisement: Data = {
        let capabilities = "multi_ack thin-pack side-band side-band-64k ofs-delta shallow no-progress include-tag multi_ack_detailed object-format=sha1 agent=git/2"
        return HTTPBackend.packetLine("# service=git-upload-pack\n") + Data("0000".utf8)
            + HTTPBackend.packetLine(Data("0000000000000000000000000000000000000000 capabilities^{}\0\(capabilities)\n".utf8))
            + Data("0000".utf8)
    }()

    @Test func anEmptyRemoteAnswersOnlyTheRightCredential() throws {
        let scratch = try Scratch()
        let backend = HTTPBackend(root: scratch.path("served"))
        defer { backend.stop() }
        let required = goodCredential.basicAuthorization
        backend.responder = { request in
            guard request.authorization == required else {
                return HTTPBackend.Answer(status: 401, headers: ["WWW-Authenticate": "Basic realm=\"test\""], body: Data())
            }
            return HTTPBackend.Answer(
                status: 200, headers: ["Content-Type": "application/x-git-upload-pack-advertisement"], body: Self.emptyAdvertisement
            )
        }
        try Fixture.initRepository(at: scratch.path("a"))
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.path("a"))
        try Fixture.commitAll(in: scratch.path("a"))
        try Fixture.withRepository(scratch.path("a")) { repo in
            var remote: OpaquePointer?
            try GitError.call { git_remote_create(&remote, repo, "origin", "https://\(backend.host)/remote.git") }
            git_remote_free(remote)
        }
        let client = HTTPBackend.client()
        let repository = try #require(try GitRepository.open(scratch.path("a")))
        let info = try #require(try repository.remoteInfo())

        let wrong = #expect(throws: GitError.self) {
            try repository.fetch(info, context: TransportContext(
                client: client, credential: HTTPCredential(username: "test", secret: "test-token-2"), for: backend.host
            ))
        }
        #expect(wrong?.kind == .authentication)
        let message = wrong?.message ?? ""
        let leaked = message.contains("test-token-2")
        #expect(!leaked)

        try repository.fetch(info, context: TransportContext(client: client, credential: goodCredential, for: backend.host))
        let result = try repository.integrate(info, identity: Fixture.author, date: Fixture.date)
        #expect(result == .nothingOnRemote)
        let last = backend.recorded.last
        #expect(last?.authorization == required)
        #expect(last?.query == "service=git-upload-pack")
    }

    @Test func plainHTTPIsRefusedWithoutAConnection() throws {
        let client = HTTPBackend.client()
        let request = SmartHTTPRequest(method: .get, url: URL(string: "http://git.example.invalid/remote.git/info/refs")!)
        let error = #expect(throws: GitError.self) {
            _ = try client.send(request, credential: goodCredential, cancellation: CancellationFlag())
        }
        #expect(error?.kind == .unsupportedRemote)
    }

    @Test(arguments: [
        ("https://github.com/a/info/refs", "https://github.com/b/info/refs", true),
        ("https://github.com/a/info/refs", "https://codeload.github.com/b/info/refs", true),
        ("https://git.example.invalid/a", "https://git.example.invalid/b", true),
        ("https://git.example.invalid/a", "https://other.example.invalid/a", false),
        ("https://git.example.invalid/a", "http://git.example.invalid/a", false),
        ("https://evilgithub.com/a", "https://x.evilgithub.com/a", false),
        ("https://x.github.com/a", "https://github.com/a", false),
        ("https://git.example.invalid/a", "https://user:pw@git.example.invalid/a", false),
    ])
    func redirectsFollowedAreSameHostHTTPS(from: String, to: String, allowed: Bool) {
        let result = URLSessionSmartHTTPClient.allowsRedirect(from: URL(string: from)!, to: URL(string: to)!, method: .get)
        #expect(result == allowed)
    }

    @Test func postsAreNeverRedirected() {
        let url = URL(string: "https://git.example.invalid/a")!
        let result = URLSessionSmartHTTPClient.allowsRedirect(from: url, to: url, method: .post)
        #expect(!result)
    }

    @Test func endpointsDropUserInformationAndLowercaseTheHost() throws {
        let endpoint = try SmartHTTPEndpoint("https://writer:test-token-1@Git.Example.Invalid/notes.git/?x=1#y")
        #expect(endpoint.host == "git.example.invalid")
        #expect(endpoint.base.absoluteString == "https://git.example.invalid/notes.git")
        let advertisement = endpoint.advertisement("git-upload-pack").absoluteString
        #expect(advertisement == "https://git.example.invalid/notes.git/info/refs?service=git-upload-pack")
        let error = #expect(throws: GitError.self) { try SmartHTTPEndpoint("http://git.example.invalid/notes.git") }
        #expect(error?.kind == .unsupportedRemote)
    }
}

/// Values appended from any thread.
final class Collected<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Value] = []

    func append(_ value: Value) { lock.withLock { stored.append(value) } }
    var values: [Value] { lock.withLock { stored } }
}
