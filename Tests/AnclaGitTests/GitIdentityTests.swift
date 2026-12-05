@testable import AnclaGit
import CLibgit2
import Foundation
import Testing

@Suite struct GitIdentityTests {
    @Test(arguments: [
        ("Test Writer", "writer@example.invalid", true),
        ("  Test Writer ", " writer@example.invalid ", true),
        ("", "writer@example.invalid", false),
        ("Test Writer", "  ", false),
        ("Test\nWriter", "writer@example.invalid", false),
        ("Test Writer", "writer@example.invalid\r", true),
        ("Test Writer\n", "writer@example.invalid\n", true),
        ("Test\rWriter", "writer@example.invalid", false),
        ("Test Writer", "writer\0@example.invalid", false),
        ("Test <Writer>", "writer@example.invalid", false),
        ("Test Writer", "<writer@example.invalid>", false),
    ])
    func validity(name: String, email: String, valid: Bool) {
        #expect(GitIdentity(name: name, email: email).isValid == valid)
    }

    @Test func identityRoundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(Fixture.author)
        let decoded = try JSONDecoder().decode(GitIdentity.self, from: data)
        #expect(decoded == Fixture.author)
    }

    @Test func repositoryIdentityIsRead() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try setConfig(["user.name": "Lorem Ipsum", "user.email": "lorem@example.invalid"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.configuredIdentity() == GitIdentity(name: "Lorem Ipsum", email: "lorem@example.invalid"))
    }

    @Test func repositoryIdentityIsTrimmed() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try setConfig(["user.name": " Lorem Ipsum ", "user.email": "lorem@example.invalid "], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.configuredIdentity() == GitIdentity(name: "Lorem Ipsum", email: "lorem@example.invalid"))
    }

    @Test(arguments: ["user.name", "user.email"])
    func halfAnIdentityIsNone(key: String) throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        try setConfig([key: "Lorem"], in: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.configuredIdentity() == nil)
    }

    @Test func noIdentityIsNone() throws {
        let scratch = try Scratch()
        try Fixture.initRepository(at: scratch.url)
        let repository = try #require(try GitRepository.open(scratch.url))
        #expect(repository.configuredIdentity() == nil)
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
