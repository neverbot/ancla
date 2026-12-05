@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct FetchingTests {
    @Test func fetchCountsTheRemoteCommits() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let client = RefusingClient()
        let repository = try #require(try GitRepository.open(pair.a))
        try repository.fetch(try #require(try repository.remoteInfo()), context: TransportContext(client: client))
        let status = try repository.status()
        #expect(status.behind == 1)
        #expect(status.ahead == 0)
        #expect(client.calls == 0)
    }

    @Test func fetchRunsOnTheWorker() async throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let worker = GitWorker()
        let opened = try await worker.open(pair.a)
        #expect(opened)
        let behind = try await worker.withRepository { repository in
            let remote = try #require(try repository.remoteInfo())
            try repository.fetch(remote, context: TransportContext(client: RefusingClient()))
            return try repository.status().behind
        }
        #expect(behind == 1)
    }

    @Test(arguments: [
        "git@github.com:example/notes.git",
        "ssh://git@git.example.invalid/notes.git",
        "git://git.example.invalid/notes.git",
        "http://git.example.invalid/notes.git",
        "C:\\notes",
    ])
    func unreachableAddressesAreRefusedBeforeConnecting(address: String) throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try Fixture.withRepository(scratch.url) { repo in
            var remote: OpaquePointer?
            try GitError.call { git_remote_create(&remote, repo, "origin", address) }
            git_remote_free(remote)
        }
        let repository = try #require(try GitRepository.open(scratch.url))
        let remote = try #require(try repository.remoteInfo())
        let client = RefusingClient()
        let error = #expect(throws: GitError.self) {
            try repository.fetch(remote, context: TransportContext(client: client))
        }
        #expect(error?.kind == .unsupportedRemote)
        #expect(client.calls == 0)
        let fetchHead = FileManager.default.fileExists(atPath: scratch.path(".git/FETCH_HEAD").path)
        #expect(!fetchHead)
    }

    @Test func theAddressIsReadAgainWhenFetching() throws {
        let pair = try Fixture.remotePair()
        let repository = try #require(try GitRepository.open(pair.a))
        let remote = try #require(try repository.remoteInfo())
        try Fixture.withRepository(pair.a) { repo in
            try GitError.call { git_remote_set_url(repo, "origin", "git@github.com:example/notes.git") }
        }
        let error = #expect(throws: GitError.self) {
            try repository.fetch(remote, context: TransportContext(client: RefusingClient()))
        }
        #expect(error?.kind == .unsupportedRemote)
    }

    @Test func cancelledBeforeFetching() throws {
        let pair = try Fixture.remotePair()
        try Fixture.write("Lorem notes, second draft.\n", "alpha.md", in: pair.b)
        try Fixture.commitAndPush(in: pair.b)
        let repository = try #require(try GitRepository.open(pair.a))
        let flag = CancellationFlag()
        flag.cancel()
        let error = #expect(throws: GitError.self) {
            try repository.fetch(try #require(try repository.remoteInfo()), context: TransportContext(client: RefusingClient(), cancellation: flag))
        }
        #expect(error?.kind == .cancelled)
        let behind = try repository.status().behind
        #expect(behind == 0)
    }

    @Test func credentialDescriptionsHideTheSecret() {
        let credential = HTTPCredential(username: "writer", secret: "test-token-1")
        let shown = "\(credential) \(String(reflecting: credential))"
        let leaked = shown.contains("test-token-1")
        #expect(!leaked)
        #expect(credential.basicAuthorization == "Basic d3JpdGVyOnRlc3QtdG9rZW4tMQ==")
    }
}
