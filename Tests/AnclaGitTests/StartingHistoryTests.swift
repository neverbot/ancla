import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct StartingHistoryTests {
    /// The folder's entries, recursively, with each file's bytes; `.git` left out.
    private func contents(of root: URL) throws -> [String: Data] {
        var found: [String: Data] = [:]
        let manager = FileManager.default
        let enumerator = try #require(manager.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]))
        let prefix = root.resolvingSymlinksInPath().path + "/"
        for case let url as URL in enumerator {
            let path = String(url.resolvingSymlinksInPath().path.dropFirst(prefix.count))
            if path == ".git" {
                enumerator.skipDescendants()
                continue
            }
            let isFile = try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            found[path] = isFile ? try Data(contentsOf: url) : Data()
        }
        return found
    }

    @Test func startsAHistoryWithoutTouchingTheFiles() throws {
        let scratch = try Scratch()
        try Fixture.write("Lorem notes.\r\nNo trailing newline", "alpha.md", in: scratch.url)
        try Fixture.write("---\ntitle: Ipsum\n---\nDolor.\n", "guides/beta.md", in: scratch.url)
        let before = try contents(of: scratch.url)
        let repository = try GitRepository.create(at: scratch.url)
        let after = try contents(of: scratch.url)
        #expect(after == before)
        let branch = repository.headBranch
        #expect(branch == "master")
        #expect(repository.isUnborn)
        let status = try repository.status()
        let paths = Set(status.changes.map(\.path))
        #expect(paths == ["alpha.md", "guides/beta.md"])
        let remote = try repository.remoteInfo()
        #expect(remote == nil)
        #expect(repository.canAddRemote)
        let reopened = try GitRepository.open(scratch.url)
        #expect(reopened != nil)
    }

    @Test func startsOnAChosenBranch() async throws {
        let scratch = try Scratch()
        let repository = try GitRepository.create(at: scratch.url, initialBranch: "notes/trunk")
        let branch = repository.headBranch
        #expect(branch == "notes/trunk")
        let other = try Scratch()
        let worker = GitWorker()
        try await worker.create(other.url, initialBranch: "lorem")
        let workerBranch = try await worker.withRepository { $0.headBranch }
        #expect(workerBranch == "lorem")
        await worker.close()
    }

    @Test(arguments: ["", "HEAD", "-lorem", "lorem..ipsum", "lorem ipsum", "lorem.lock", "lorem/", "lorem~1"])
    func refusesAnIllegalBranchName(name: String) throws {
        let valid = GitRepository.isValidBranchName(name)
        #expect(!valid)
        let scratch = try Scratch()
        #expect(throws: GitError.self) { try GitRepository.create(at: scratch.url, initialBranch: name) }
        let entries = try FileManager.default.contentsOfDirectory(atPath: scratch.url.path)
        #expect(entries.isEmpty)
    }

    @Test(arguments: ["master", "main", "notes/trunk", "lorem-ipsum_2"])
    func acceptsALegalBranchName(name: String) {
        let valid = GitRepository.isValidBranchName(name)
        #expect(valid)
    }

    @Test func neverStartsOverAnExistingRepository() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        let head = try Fixture.headCommit(in: scratch.url)
        let error = #expect(throws: GitError.self) { try GitRepository.create(at: scratch.url) }
        #expect(error?.kind == .exists)
        let after = try Fixture.headCommit(in: scratch.url)
        #expect(after == head)
    }

    @Test func refusesAFolderWithAGitFile() throws {
        let scratch = try Scratch()
        try Fixture.write("gitdir: elsewhere\n", ".git", in: scratch.url)
        let error = #expect(throws: GitError.self) { try GitRepository.create(at: scratch.url) }
        #expect(error?.kind == .exists)
        let text = try String(contentsOf: scratch.path(".git"), encoding: .utf8)
        #expect(text == "gitdir: elsewhere\n")
    }

    @Test func theWorkerKeepsTheNewRepository() async throws {
        let scratch = try Scratch()
        try Fixture.write("Lorem notes.\n", "alpha.md", in: scratch.url)
        let worker = GitWorker()
        let opened = try await worker.open(scratch.url)
        #expect(!opened)
        try await worker.create(scratch.url)
        let branch = try await worker.withRepository { $0.headBranch }
        #expect(branch == "master")
        await worker.close()
    }

    // MARK: - Adding a remote

    @Test func addsAnHTTPSRemoteWithoutUpstream() throws {
        let scratch = try Scratch()
        let repository = try GitRepository.create(at: scratch.url)
        try repository.addRemote(url: URL(string: "https://example.invalid/lorem/notes.git")!)
        let info = try #require(try repository.remoteInfo())
        #expect(info.name == "origin")
        #expect(info.url == .https(URL(string: "https://example.invalid/lorem/notes.git")!))
        #expect(info.remoteBranch == "master")
        #expect(!info.hasUpstream)
        #expect(!repository.canAddRemote)
        let config = try String(contentsOf: scratch.path(".git/config"), encoding: .utf8)
        #expect(config.contains("url = https://example.invalid/lorem/notes.git"))
        #expect(!config.contains("hooksPath"))
    }

    @Test(arguments: [
        "http://example.invalid/lorem/notes.git",
        "https://lorem@example.invalid/lorem/notes.git",
        "https://lorem:test-token-1@example.invalid/lorem/notes.git",
        "ssh://git@example.invalid/lorem/notes.git",
    ])
    func addRemoteTakesOnlyPlainHTTPS(address: String) throws {
        let scratch = try Scratch()
        let repository = try GitRepository.create(at: scratch.url)
        let config = scratch.path(".git/config")
        let before = try Data(contentsOf: config)
        #expect(throws: GitError.self) { try repository.addRemote(url: URL(string: address)!) }
        let after = try Data(contentsOf: config)
        #expect(after == before)
    }

    @Test func addRemoteRefusesASecondRemote() throws {
        let scratch = try Scratch()
        let repository = try GitRepository.create(at: scratch.url)
        try repository.addRemote(url: URL(string: "https://example.invalid/lorem/notes.git")!)
        let error = #expect(throws: GitError.self) {
            try repository.addRemote("other", url: URL(string: "https://example.invalid/lorem/other.git")!)
        }
        #expect(error?.kind == .exists)
    }

    @Test func addRemoteRefusesAnAddressRewrittenAwayFromHTTPS() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.withRepository(scratch.url) { repo in
            var config: OpaquePointer?
            try GitError.call { git_repository_config(&config, repo) }
            defer { git_config_free(config) }
            var local: OpaquePointer?
            try GitError.call { git_config_open_level(&local, config, GIT_CONFIG_LEVEL_LOCAL) }
            defer { git_config_free(local) }
            try GitError.call { git_config_set_string(local, "url.git@example.invalid:.pushInsteadOf", "https://example.invalid/") }
        }
        let config = scratch.path(".git/config")
        let before = try Data(contentsOf: config)
        let repository = try #require(try GitRepository.open(scratch.url))
        let error = #expect(throws: GitError.self) {
            try repository.addRemote(url: URL(string: "https://example.invalid/lorem/notes.git")!)
        }
        #expect(error?.kind == .unsupportedRemote)
        let after = try Data(contentsOf: config)
        #expect(after == before)
    }

    // MARK: - Typed addresses

    @Test func typedAddresses() {
        let empty = TypedRemoteAddress("  \n")
        #expect(empty == .empty)
        let plain = TypedRemoteAddress(" https://example.invalid/lorem/notes.git\n")
        #expect(plain == .https(URL(string: "https://example.invalid/lorem/notes.git")!))
        let withUser = TypedRemoteAddress("https://lorem:test-token-1@example.invalid/lorem/notes")
        #expect(withUser == .https(URL(string: "https://example.invalid/lorem/notes")!))
        let gitHubSSH = TypedRemoteAddress("git@github.com:lorem/notes.git")
        #expect(gitHubSSH == .notHTTPS(suggestion: URL(string: "https://github.com/lorem/notes.git")!))
        let otherSSH = TypedRemoteAddress("git@example.invalid:lorem/notes.git")
        #expect(otherSSH == .notHTTPS(suggestion: nil))
        let http = TypedRemoteAddress("http://example.invalid/lorem/notes.git")
        #expect(http == .notHTTPS(suggestion: nil))
        let hostOnly = TypedRemoteAddress("https://example.invalid/")
        #expect(hostOnly == .invalid)
        let query = TypedRemoteAddress("https://example.invalid/lorem/notes?tab=files")
        #expect(query == .invalid)
        let words = TypedRemoteAddress("lorem ipsum")
        #expect(words == .invalid)
        let url = plain.url
        #expect(url == URL(string: "https://example.invalid/lorem/notes.git")!)
        let noURL = http.url
        #expect(noURL == nil)
    }
}
