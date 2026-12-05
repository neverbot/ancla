import AnclaGit
import Foundation
import Testing

@Suite struct RemoteURLTests {
    @Test func https() {
        let url = RemoteURL("https://someone@github.com/example/notes.git")
        #expect(url == .https(URL(string: "https://github.com/example/notes.git")!, username: "someone"))
        #expect(url.username == "someone")
        #expect(url.httpsAlternative == nil)
    }

    @Test func httpsWithoutUserName() {
        let url = RemoteURL("https://git.example.invalid:8443/lorem/notes")
        #expect(url == .https(URL(string: "https://git.example.invalid:8443/lorem/notes")!))
        #expect(url.username == nil)
    }

    @Test func passwordIsDroppedAndUserNameKept() {
        let url = RemoteURL("https://lorem:test-token-1@git.example.invalid/notes.git")
        #expect(url == .https(URL(string: "https://git.example.invalid/notes.git")!, username: "lorem"))
        let text = "\(url) \(String(reflecting: url))"
        #expect(!text.contains("test-token-1"))
    }

    @Test func passwordWithAtSignIsDropped() {
        let url = RemoteURL("https://lorem:p@ss@git.example.invalid/notes.git")
        #expect(url == .https(URL(string: "https://git.example.invalid/notes.git")!, username: "lorem"))
    }

    @Test(arguments: [
        "ghp_" + String(repeating: "A", count: 36),
        "ghp_" + String(repeating: "A", count: 36) + ":x-oauth-basic",
        String(repeating: "0a", count: 20),
    ])
    func tokenInPlaceOfAUserNameIsDropped(userinfo: String) {
        let url = RemoteURL("https://\(userinfo)@github.com/example/notes.git")
        #expect(url == .https(URL(string: "https://github.com/example/notes.git")!))
        #expect(url.username == nil)
    }

    @Test func percentEncodedUserNameIsDecoded() {
        #expect(RemoteURL("https://lorem%40example.invalid@git.example.invalid/notes.git").username == "lorem@example.invalid")
    }

    @Test func scpLikeIsSSH() {
        let url = RemoteURL("git@github.com:example/notes.git")
        #expect(url == .ssh(host: "github.com", path: "example/notes.git"))
        #expect(url.httpsAlternative == URL(string: "https://github.com/example/notes.git"))
        #expect(url.username == nil)
    }

    @Test(arguments: [
        ("ssh://git@github.com/example/notes.git", "https://github.com/example/notes.git"),
        ("git+ssh://git@GitHub.com/example/notes", "https://github.com/example/notes"),
        ("ssh+git://git@github.com:22/example/notes.git", "https://github.com/example/notes.git"),
        ("ssh://git@ssh.github.com:443/example/notes.git", "https://github.com/example/notes.git"),
        ("github.com:example/notes.git", "https://github.com/example/notes.git"),
        ("git@github.com:/example/notes.git", "https://github.com/example/notes.git"),
    ])
    func sshOnGitHubHasAnAlternative(string: String, alternative: String) {
        let url = RemoteURL(string)
        #expect(url.httpsAlternative == URL(string: alternative))
    }

    @Test(arguments: [
        "git@github.com:notes.git",
        "git@github.com:example/notes/extra.git",
        "git@github.com:example/../notes.git",
        "ssh://git@github.com/",
    ])
    func gitHubPathsThatNameNoRepositoryHaveNoAlternative(string: String) {
        #expect(RemoteURL(string).httpsAlternative == nil)
    }

    @Test func sshOnOtherHostHasNoAlternative() {
        let url = RemoteURL("ssh://git@git.example.invalid/notes.git")
        #expect(url == .ssh(host: "git.example.invalid", path: "/notes.git"))
        #expect(url.httpsAlternative == nil)
    }

    @Test func scpLikeWithBracketedHost() {
        #expect(RemoteURL("git@[git.example.invalid]:notes.git") == .ssh(host: "git.example.invalid", path: "notes.git"))
    }

    @Test func hostsAreLowercase() {
        #expect(RemoteURL("HTTPS://Lorem@GitHub.com:8443/Example/Notes.git")
            == .https(URL(string: "https://github.com:8443/Example/Notes.git")!, username: "Lorem"))
        #expect(RemoteURL("HTTP://Example.INVALID/Notes.git") == .insecureHTTP(URL(string: "http://example.invalid/Notes.git")!))
        #expect(RemoteURL("SSH://git@GitHub.com/Example/Notes.git") == .ssh(host: "github.com", path: "/Example/Notes.git"))
        #expect(RemoteURL("git@GitHub.COM:Example/Notes.git") == .ssh(host: "github.com", path: "Example/Notes.git"))
        #expect(RemoteURL("GIT://Example.INVALID/notes.git") == .gitProtocol(host: "example.invalid"))
    }

    @Test func others() {
        #expect(RemoteURL("http://example.invalid/notes.git") == .insecureHTTP(URL(string: "http://example.invalid/notes.git")!))
        #expect(RemoteURL("git://example.invalid/notes.git") == .gitProtocol(host: "example.invalid"))
        #expect(RemoteURL("/tmp/remote.git") == .local("/tmp/remote.git"))
        #expect(RemoteURL("../remote.git") == .local("../remote.git"))
        #expect(RemoteURL("file:///tmp/remote.git") == .local("/tmp/remote.git"))
        #expect(RemoteURL("C:\\x") == .unknown("C:\\x"))
        #expect(RemoteURL("") == .unknown(""))
        #expect(RemoteURL("https:///notes.git") == .unknown("https:///notes.git"))
    }

    @Test func insecureHTTPKeepsTheUserNameOnly() {
        let url = RemoteURL("http://lorem:test-token-1@example.invalid/notes.git")
        #expect(url == .insecureHTTP(URL(string: "http://example.invalid/notes.git")!, username: "lorem"))
        #expect(url.username == "lorem")
    }

    @Test func unknownAddressesHoldNoCredentials() {
        let url = RemoteURL("ftp://lorem:test-token-1@example.invalid/notes.git")
        guard case .unknown(let text) = url else {
            Issue.record("expected an unknown address, got \(url)")
            return
        }
        #expect(!text.contains("test-token-1"))
        #expect(!text.contains("lorem"))
    }

    @Test func scpLikeAddressWithAPasswordHoldsNoCredentials() {
        let url = RemoteURL("lorem:test-token-1@git.example.invalid:notes.git")
        #expect(!String(reflecting: url).contains("test-token-1"))
    }

    @Test(arguments: [
        ("https://git.example.invalid/notes.git", true),
        ("/tmp/lorem/notes.git", true),
        ("file:///tmp/lorem/notes.git", true),
        ("git@github.com:example/notes.git", false),
        ("git://git.example.invalid/notes.git", false),
        ("http://git.example.invalid/notes.git", false),
        ("ftp://example.invalid/notes.git", false),
    ])
    func onlyHTTPSAndLocalAddressesAreReachable(address: String, expected: Bool) {
        let reachable = RemoteURL(address).isReachable
        #expect(reachable == expected)
    }
}
