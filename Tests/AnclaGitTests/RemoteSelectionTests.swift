@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct RemoteSelectionTests {
    @Test func noRemotesIsNone() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(try repository.remoteInfo() == nil)
    }

    @Test func theOnlyRemoteIsChosen() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("backup", "https://git.example.invalid/backup.git", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        let url = RemoteURL.https(URL(string: "https://git.example.invalid/backup.git")!)
        #expect(info == RemoteInfo(name: "backup", url: url, pushURL: url, remoteBranch: "main", hasUpstream: false))
    }

    @Test func originIsPreferredWithoutAnUpstream() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("backup", "https://git.example.invalid/backup.git", in: scratch.url)
        try addRemote("origin", "https://git.example.invalid/notes.git", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.name == "origin")
        #expect(info.url == .https(URL(string: "https://git.example.invalid/notes.git")!))
        #expect(info.remoteBranch == "main")
        #expect(!info.hasUpstream)
    }

    @Test func severalRemotesWithoutOriginIsNone() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("backup", "https://git.example.invalid/backup.git", in: scratch.url)
        try addRemote("mirror", "https://git.example.invalid/mirror.git", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(try repository.remoteInfo() == nil)
    }

    @Test func upstreamRemoteWins() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "https://git.example.invalid/notes.git", in: scratch.url)
        try addRemote("backup", "https://git.example.invalid/backup.git", in: scratch.url)
        try setConfig(["branch.main.remote": "backup", "branch.main.merge": "refs/heads/trunk"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.name == "backup")
        #expect(info.remoteBranch == "trunk")
        #expect(info.hasUpstream)
    }

    @Test func upstreamOnACommittedBranch() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes\n", "alpha.md", in: scratch.url)
        try Fixture.commitAll(in: scratch.url)
        try addRemote("backup", "https://git.example.invalid/backup.git", in: scratch.url)
        try setConfig(["branch.main.remote": "backup", "branch.main.merge": "refs/heads/main"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.name == "backup")
        #expect(info.remoteBranch == "main")
        #expect(info.hasUpstream)
    }

    @Test(arguments: [
        ["branch.main.remote": "gone", "branch.main.merge": "refs/heads/main"],
        ["branch.main.remote": ".", "branch.main.merge": "refs/heads/main"],
        ["branch.main.remote": "backup", "branch.main.merge": "refs/tags/v1"],
        ["branch.main.remote": "backup"],
    ])
    func unusableUpstreamFallsBack(settings: [String: String]) throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "https://git.example.invalid/notes.git", in: scratch.url)
        try addRemote("backup", "https://git.example.invalid/backup.git", in: scratch.url)
        try setConfig(settings, in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.name == "origin")
        #expect(info.remoteBranch == "main")
        #expect(!info.hasUpstream)
    }

    @Test func detachedHeadIsNone() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try Fixture.write("Lorem notes\n", "alpha.md", in: scratch.url)
        let commit = try Fixture.commitAll(in: scratch.url)
        try addRemote("origin", "https://git.example.invalid/notes.git", in: scratch.url)
        try Fixture.withRepository(scratch.url) { repo in
            var id = git_oid()
            try GitError.call { git_oid_fromstr(&id, commit) }
            try GitError.call { git_repository_set_head_detached(repo, &id) }
        }
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(try repository.remoteInfo() == nil)
    }

    @Test func pushURLIsReported() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "https://git.example.invalid/notes.git", in: scratch.url)
        try setConfig(["remote.origin.pushurl": "git@git.example.invalid:notes.git"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.url == .https(URL(string: "https://git.example.invalid/notes.git")!))
        #expect(info.pushURL == .ssh(host: "git.example.invalid", path: "notes.git"))
        #expect(info.hasSeparatePushURL)
    }

    @Test func pushURLEqualToTheURLIsStillSeparate() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "git@github.com:lorem/notes.git", in: scratch.url)
        try setConfig(["remote.origin.pushurl": "git@github.com:lorem/notes.git"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.pushURL == info.url)
        #expect(info.hasSeparatePushURL)
    }

    @Test func noPushURLIsNotSeparate() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "git@github.com:lorem/notes.git", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(!info.hasSeparatePushURL)
    }

    @Test func credentialsInTheConfiguredURLAreNotReturned() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "https://lorem:test-token-1@git.example.invalid/notes.git", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.url == .https(URL(string: "https://git.example.invalid/notes.git")!, username: "lorem"))
        let text = String(reflecting: info)
        #expect(!text.contains("test-token-1"))
    }

    @Test func setRemoteURLChangesTheRemote() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "git@github.com:example/notes.git", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let before = try #require(try repository.remoteInfo())
        let alternative = try #require(before.url.httpsAlternative)
        try repository.setRemoteURL("origin", to: alternative)
        let after = try #require(try repository.remoteInfo())
        let expected = RemoteURL.https(URL(string: "https://github.com/example/notes.git")!)
        #expect(after.url == expected)
        #expect(after.pushURL == expected)
        let config = try String(contentsOf: scratch.path(".git/config"), encoding: .utf8)
        #expect(config.contains("url = https://github.com/example/notes.git"))
        #expect(!config.contains("symlinks = false"))
    }

    @Test func setRemoteURLRefusesUnknownRemotes() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(throws: GitError.self) {
            try repository.setRemoteURL("origin", to: URL(string: "https://github.com/example/notes.git")!)
        }
        let config = try String(contentsOf: scratch.path(".git/config"), encoding: .utf8)
        #expect(!config.contains("remote"))
    }

    @Test(arguments: [
        "http://github.com/example/notes.git",
        "https://lorem@github.com/example/notes.git",
        "https://lorem:test-token-1@github.com/example/notes.git",
        "ssh://git@github.com/example/notes.git",
    ])
    func setRemoteURLTakesOnlyPlainHTTPS(address: String) throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "git@github.com:example/notes.git", in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(throws: GitError.self) {
            try repository.setRemoteURL("origin", to: URL(string: address)!)
        }
        let info = try #require(try repository.remoteInfo())
        #expect(info.url == .ssh(host: "github.com", path: "example/notes.git"))
    }

    @Test func remoteWithoutAURLIsNone() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try setConfig(["remote.origin.pushurl": "https://git.example.invalid/notes.git"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(try repository.remoteInfo() == nil)
    }

    @Test func remoteWithAnEmptyURLIsNone() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try setConfig(["remote.origin.url": ""], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(try repository.remoteInfo() == nil)
    }

    @Test func insteadOfRewritesBothAddresses() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "short:notes.git", in: scratch.url)
        try setConfig(["url.https://git.example.invalid/.insteadOf": "short:"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        let expected = RemoteURL.https(URL(string: "https://git.example.invalid/notes.git")!)
        #expect(info.url == expected)
        #expect(info.pushURL == expected)
    }

    @Test func pushInsteadOfRewritesOnlyThePushAddress() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "https://git.example.invalid/notes.git", in: scratch.url)
        try setConfig(["url.git@git.example.invalid:.pushInsteadOf": "https://git.example.invalid/"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.url == .https(URL(string: "https://git.example.invalid/notes.git")!))
        #expect(info.pushURL == .ssh(host: "git.example.invalid", path: "notes.git"))
    }

    @Test func explicitPushURLGetsInsteadOf() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "https://git.example.invalid/notes.git", in: scratch.url)
        try setConfig([
            "remote.origin.pushurl": "short:mirror.git",
            "url.https://mirror.example.invalid/.insteadOf": "short:",
        ], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        let info = try #require(try repository.remoteInfo())
        #expect(info.pushURL == .https(URL(string: "https://mirror.example.invalid/mirror.git")!))
    }

    @Test(arguments: [
        "url.git@github.com:.insteadOf",
        "url.git@github.com:.pushInsteadOf",
    ])
    func setRemoteURLRefusesAnAddressRewrittenAwayFromHTTPS(key: String) throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try addRemote("origin", "git@github.com:example/notes.git", in: scratch.url)
        try setConfig([key: "https://github.com/"], in: scratch.url)
        let config = scratch.path(".git/config")
        let before = try Data(contentsOf: config)
        let repository = try #require(try GitRepository.open(scratch.url))
        let error = #expect(throws: GitError.self) {
            try repository.setRemoteURL("origin", to: URL(string: "https://github.com/example/notes.git")!)
        }
        #expect(error?.kind == .unsupportedRemote)
        let after = try Data(contentsOf: config)
        #expect(after == before)
    }

    private func addRemote(_ name: String, _ url: String, in root: URL) throws {
        try Fixture.withRepository(root) { repo in
            var remote: OpaquePointer?
            try GitError.call { git_remote_create(&remote, repo, name, url) }
            git_remote_free(remote)
        }
    }

    private func setConfig(_ values: [String: String], in root: URL) throws {
        try Fixture.withRepository(root) { repo in
            var config: OpaquePointer?
            try GitError.call { git_repository_config(&config, repo) }
            defer { git_config_free(config) }
            var local: OpaquePointer?
            try GitError.call { git_config_open_level(&local, config, GIT_CONFIG_LEVEL_LOCAL) }
            defer { git_config_free(local) }
            for (key, value) in values {
                try GitError.call { git_config_set_string(local, key, value) }
            }
        }
    }
}
