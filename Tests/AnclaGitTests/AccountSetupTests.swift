@testable import AnclaGit
import Foundation
import Testing

@Suite struct IdentityResolutionTests {
    private let repository = GitIdentity(name: "Repository Writer", email: "repository@example.invalid")
    private let app = GitIdentity(name: "App Writer", email: "app@example.invalid")
    private let gitHub = GitIdentity(name: "writer", email: "42+writer@users.noreply.github.com")

    @Test func theRepositoryComesFirst() {
        let decision = IdentityDecision(repository: repository, app: app, suggestion: gitHub)
        #expect(decision == .use(repository, .repository))
        #expect(decision.identity == repository)
    }

    @Test func thenTheAppsOwn() {
        let decision = IdentityDecision(repository: nil, app: app, suggestion: gitHub)
        #expect(decision == .use(app, .app))
    }

    @Test func aSuggestionIsNeverUsedWithoutConfirmation() {
        let decision = IdentityDecision(repository: nil, app: nil, suggestion: gitHub)
        #expect(decision == .ask(suggestion: gitHub))
        #expect(decision.identity == nil)
    }

    @Test func invalidOnesAreSkippedAndTrimmed() {
        let blank = GitIdentity(name: " ", email: "app@example.invalid")
        let padded = GitIdentity(name: " App Writer ", email: " app@example.invalid\n")
        #expect(IdentityDecision(repository: blank, app: padded, suggestion: nil) == .use(app, .app))
        let badSuggestion = GitIdentity(name: "writer", email: "")
        #expect(IdentityDecision(repository: nil, app: blank, suggestion: badSuggestion) == .ask(suggestion: nil))
    }

    @Test func noneAtAll() {
        let decision = IdentityDecision(repository: nil, app: nil, suggestion: nil)
        #expect(decision == .ask(suggestion: nil))
    }
}

@Suite struct CredentialCheckTests {
    @Test func noErrorIsAccepted() {
        #expect(CredentialCheck(error: nil) == .accepted)
    }

    @Test(arguments: [GitError.Kind.authentication, .remoteNotFound])
    func refusedByTheRemote(kind: GitError.Kind) {
        let check = CredentialCheck(error: GitError(kind: kind, message: "refused"))
        #expect(check == .refused)
    }

    @Test(arguments: [GitError.Kind.network, .timeout, .unsupportedRemote])
    func notTried(kind: GitError.Kind) {
        let check = CredentialCheck(error: GitError(kind: kind, message: "unreachable"))
        #expect(check == .unverified)
    }

    @Test func cancelled() {
        let check = CredentialCheck(error: GitError(kind: .cancelled, message: "stopped"))
        #expect(check == .cancelled)
    }
}

@Suite struct AccountSetupTests {
    private let start = Date(timeIntervalSince1970: 1_000_000)
    private let remote = URL(string: "https://github.com/writer/lorem-notes.git")!
    private let installations = "https://api.github.com/user/installations?per_page=100&page=1"

    private func appAccount() -> StoredAccount {
        StoredAccount(
            host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1",
            accessExpiry: start.addingTimeInterval(3_600), refreshToken: "test-refresh-1",
            refreshExpiry: start.addingTimeInterval(1_000_000))
    }

    private func credentials(_ store: any SecretStore, _ poster: FakePoster, flow: Bool = true) -> AccountCredentials {
        let clock = TestClock(start: start)
        let deviceFlow = GitHubDeviceFlow(clientID: "test-client", poster: poster, now: clock.now, sleep: clock.sleep)
        return AccountCredentials(store: store, flow: flow ? deviceFlow : nil, now: clock.now)
    }

    @Test func storedAccountReportsTheStoresError() async throws {
        let accounts = credentials(UnreadableStore(), FakePoster([]))
        await #expect(throws: CredentialError.keychainDenied) { try await accounts.storedAccount(for: "github.com") }
    }

    @Test func storedAccountReadsTheLowercaseHost() async throws {
        let accounts = credentials(MemorySecretStore(), FakePoster([]))
        try await accounts.save(StoredAccount(host: "git.example.invalid", kind: .token, username: "lorem", accessToken: "test-token-1"))
        let account = try await accounts.storedAccount(for: "Git.Example.invalid")
        #expect(account?.kind == .token)
    }

    @Test func suggestedIdentityComesFromTheProfileAndKeepsTheLogin() async throws {
        let poster = FakePoster([.json("https://api.github.com/user", #"{"login":"writer","id":42,"name":null}"#)])
        let store = MemorySecretStore()
        let accounts = credentials(store, poster)
        try await accounts.save(appAccount())
        let identity = await accounts.suggestedIdentity(for: "github.com")
        #expect(identity == GitIdentity(name: "writer", email: "42+writer@users.noreply.github.com"))
        let stored = await accounts.account(for: "github.com")
        #expect(stored?.login == "writer")
    }

    @Test func noSuggestionForAPastedToken() async throws {
        let poster = FakePoster([.json("https://api.github.com/user", #"{"login":"writer","id":42,"name":null}"#)])
        let accounts = credentials(MemorySecretStore(), poster)
        try await accounts.save(StoredAccount(host: "github.com", kind: .token, username: "x-access-token", accessToken: "test-token-1"))
        let identity = await accounts.suggestedIdentity(for: "github.com")
        #expect(identity == nil)
        #expect(poster.unused == 1)
    }

    @Test func aMissingInstallationIsDiagnosed() async throws {
        let poster = FakePoster([.json(installations, #"{"total_count":0,"installations":[]}"#)])
        let accounts = credentials(MemorySecretStore(), poster)
        try await accounts.save(appAccount())
        let found = await accounts.diagnose(.repositoryNotFound(host: "github.com"), remote: remote)
        #expect(found == .notInstalled(host: "github.com"))
        let refused = FakePoster([.json(installations, #"{"total_count":0,"installations":[]}"#)])
        let other = credentials(MemorySecretStore(), refused)
        try await other.save(appAccount())
        let asked = await other.diagnose(.needsCredential(host: "github.com"), remote: remote)
        #expect(asked == .notInstalled(host: "github.com"))
    }

    @Test func anInstalledAppLeavesTheProblem() async throws {
        let poster = FakePoster([.json(installations, #"{"total_count":1,"installations":[{"id":7,"account":{"login":"writer"},"repository_selection":"all"}]}"#)])
        let accounts = credentials(MemorySecretStore(), poster)
        try await accounts.save(appAccount())
        let found = await accounts.diagnose(.repositoryNotFound(host: "github.com"), remote: remote)
        #expect(found == .repositoryNotFound(host: "github.com"))
    }

    @Test func onlyAppAccountsOnGitHubAreAsked() async throws {
        let poster = FakePoster([.json(installations, #"{"total_count":0,"installations":[]}"#)])
        let accounts = credentials(MemorySecretStore(), poster)
        try await accounts.save(StoredAccount(host: "github.com", kind: .token, username: "x-access-token", accessToken: "test-token-1"))
        let token = await accounts.diagnose(.repositoryNotFound(host: "github.com"), remote: remote)
        #expect(token == .repositoryNotFound(host: "github.com"))
        let elsewhere = await accounts.diagnose(.needsCredential(host: "git.example.invalid"), remote: URL(string: "https://git.example.invalid/writer/notes.git"))
        #expect(elsewhere == .needsCredential(host: "git.example.invalid"))
        let offline = await accounts.diagnose(.offline, remote: remote)
        #expect(offline == .offline)
        #expect(poster.unused == 1)
    }

    @Test func aFailedQuestionLeavesTheProblem() async throws {
        let poster = FakePoster([.fail(installations, .network)])
        let accounts = credentials(MemorySecretStore(), poster)
        try await accounts.save(appAccount())
        let found = await accounts.diagnose(.repositoryNotFound(host: "github.com"), remote: remote)
        #expect(found == .repositoryNotFound(host: "github.com"))
    }

    @Test func withoutSignInNothingIsAsked() async throws {
        let poster = FakePoster([.json(installations, #"{"total_count":0,"installations":[]}"#)])
        let accounts = credentials(MemorySecretStore(), poster, flow: false)
        try await accounts.save(appAccount())
        let found = await accounts.diagnose(.repositoryNotFound(host: "github.com"), remote: remote)
        #expect(found == .repositoryNotFound(host: "github.com"))
    }
}

/// A store the user refused access to.
private final class UnreadableStore: SecretStore, @unchecked Sendable {
    func read(account: String) throws -> Data? { throw CredentialError.keychainDenied }
    func write(_ data: Data, account: String) throws { throw CredentialError.keychainDenied }
    func delete(account: String) throws { throw CredentialError.keychainDenied }
}
