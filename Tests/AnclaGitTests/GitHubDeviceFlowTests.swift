@testable import AnclaGit
import Foundation
import Testing

@Suite struct GitHubDeviceFlowTests {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func flow(_ poster: FakePoster, _ clock: TestClock) -> GitHubDeviceFlow {
        GitHubDeviceFlow(clientID: "test-client", poster: poster, now: clock.now, sleep: clock.sleep)
    }

    @Test func requestsACodeWithTheClientIDOnly() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode)])
        let code = try await flow(poster, clock).requestCode()
        #expect(code.userCode == "ABCD-EFGH")
        #expect(code.deviceCode == "test-device-1")
        #expect(code.verificationURL == URL(string: "https://github.com/login/device"))
        #expect(code.expiresAt == start.addingTimeInterval(900))
        #expect(code.interval == .seconds(5))
        #expect(poster.forms == [["client_id": "test-client"]])
    }

    @Test func deviceCodeDescriptionsHideTheDeviceCode() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode)])
        let code = try await flow(poster, clock).requestCode()
        let described = String(describing: code) + String(reflecting: code)
        var dumped = ""
        dump(code, to: &dumped)
        let leaked = described.contains("test-device-1") || dumped.contains("test-device-1")
        #expect(leaked == false)
    }

    @Test func refusesAVerificationAddressOutsideGitHub() async {
        let clock = TestClock(start: start)
        let body = GitHubScript.deviceCode.replacingOccurrences(of: "https://github.com/login/device", with: "https://elsewhere.example.invalid/device")
        let poster = FakePoster([.json(GitHubScript.deviceCodeURL, body)])
        await #expect(throws: DeviceFlowError.self) { try await flow(poster, clock).requestCode() }
    }

    @Test(arguments: [
        (#"{"error":"device_flow_disabled"}"#, 400, DeviceFlowError.disabled),
        (#"{"error":"incorrect_client_credentials"}"#, 400, DeviceFlowError.badClientID),
        ("Not Found", 404, DeviceFlowError.badClientID),
    ])
    func codeRequestFailures(body: String, status: Int, expected: DeviceFlowError) async {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json(GitHubScript.deviceCodeURL, body, status: status)])
        await #expect(throws: expected) { try await flow(poster, clock).requestCode() }
    }

    @Test func slowDownStretchesTheInterval() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([
            .json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode),
            .json(GitHubScript.tokenURL, #"{"error":"authorization_pending"}"#),
            .json(GitHubScript.tokenURL, #"{"error":"slow_down","interval":10}"#),
            .json(GitHubScript.tokenURL, GitHubScript.token("test-access-1", refresh: "test-refresh-1")),
        ])
        let flow = flow(poster, clock)
        let code = try await flow.requestCode()
        let account = try await flow.waitForToken(code)
        #expect(code.userCode == "ABCD-EFGH")
        #expect(clock.sleeps == [.seconds(5), .seconds(5), .seconds(10)])
        #expect(account.accessToken == "test-access-1")
        #expect(account.refreshToken == "test-refresh-1")
        #expect(account.host == "github.com")
        #expect(account.kind == .gitHubApp)
        #expect(account.username == "x-access-token")
        let expiry = try #require(account.accessExpiry)
        #expect(expiry == clock.start.addingTimeInterval(20 + 28800))
        let refreshExpiry = try #require(account.refreshExpiry)
        #expect(refreshExpiry == clock.start.addingTimeInterval(20 + 15_897_600))
        let form = poster.forms[1]
        #expect(form["grant_type"] == "urn:ietf:params:oauth:grant-type:device_code")
        #expect(form["device_code"] == "test-device-1")
        #expect(form["client_id"] == "test-client")
        #expect(form["client_secret"] == nil)
    }

    @Test func slowDownWithoutAnIntervalAddsFiveSeconds() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([
            .json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode),
            .json(GitHubScript.tokenURL, #"{"error":"slow_down"}"#),
            .json(GitHubScript.tokenURL, GitHubScript.token("test-access-1", refresh: "test-refresh-1")),
        ])
        let flow = flow(poster, clock)
        _ = try await flow.waitForToken(try await flow.requestCode())
        #expect(clock.sleeps == [.seconds(5), .seconds(10)])
    }

    @Test func expiresByTheClock() async throws {
        let clock = TestClock(start: start)
        let body = GitHubScript.deviceCode.replacingOccurrences(of: #""expires_in":900"#, with: #""expires_in":12"#)
        let poster = FakePoster([
            .json(GitHubScript.deviceCodeURL, body),
            .json(GitHubScript.tokenURL, #"{"error":"authorization_pending"}"#),
            .json(GitHubScript.tokenURL, #"{"error":"authorization_pending"}"#),
            .json(GitHubScript.tokenURL, #"{"error":"authorization_pending"}"#),
        ])
        let flow = flow(poster, clock)
        let code = try await flow.requestCode()
        await #expect(throws: DeviceFlowError.expired) { try await flow.waitForToken(code) }
        #expect(poster.unused == 1)
    }

    @Test(arguments: [
        (#"{"error":"expired_token"}"#, DeviceFlowError.expired),
        (#"{"error":"token_expired"}"#, DeviceFlowError.expired),
        (#"{"error":"access_denied"}"#, DeviceFlowError.denied),
        (#"{"error":"device_flow_disabled"}"#, DeviceFlowError.disabled),
        (#"{"error":"incorrect_client_credentials"}"#, DeviceFlowError.badClientID),
        (#"{"error":"incorrect_device_code"}"#, DeviceFlowError.unexpected("GitHub refused the sign-in (incorrect_device_code).")),
    ])
    func pollingErrors(body: String, expected: DeviceFlowError) async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([
            .json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode),
            .json(GitHubScript.tokenURL, body),
        ])
        let flow = flow(poster, clock)
        let code = try await flow.requestCode()
        await #expect(throws: expected) { try await flow.waitForToken(code) }
    }

    @Test func errorsNeverQuoteWhatGitHubSent() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([
            .json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode),
            .json(GitHubScript.tokenURL, #"{"error":"<b>test-token-9</b>"}"#),
            .json(GitHubScript.tokenURL, #"{"access_token":"test-token-9" "#),
        ])
        let flow = flow(poster, clock)
        let code = try await flow.requestCode()
        for _ in 0..<2 {
            do {
                _ = try await flow.waitForToken(code)
                Issue.record("expected a failure")
            } catch {
                let text = String(describing: error)
                let leaked = text.contains("test-token-9")
                #expect(leaked == false)
            }
        }
    }

    @Test func aBriefNetworkFailureKeepsPolling() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([
            .json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode),
            .fail(GitHubScript.tokenURL, .network),
            .json(GitHubScript.tokenURL, GitHubScript.token("test-access-1", refresh: "test-refresh-1")),
        ])
        let flow = flow(poster, clock)
        let account = try await flow.waitForToken(try await flow.requestCode())
        #expect(account.accessToken == "test-access-1")
    }

    @Test func cancellationStopsPolling() async throws {
        let poster = FakePoster([.json(GitHubScript.deviceCodeURL, GitHubScript.deviceCode)])
        let flow = GitHubDeviceFlow(clientID: "test-client", poster: poster, sleep: { _ in try await Task.sleep(for: .seconds(60)) })
        let code = try await flow.requestCode()
        let waiting = Task { try await flow.waitForToken(code) }
        waiting.cancel()
        await #expect(throws: CancellationError.self) { try await waiting.value }
    }

    @Test func refreshSendsTheRefreshTokenWithoutASecret() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json(GitHubScript.tokenURL, GitHubScript.token("test-access-2", refresh: "test-refresh-2"))])
        let old = StoredAccount(
            host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1",
            accessExpiry: start, refreshToken: "test-refresh-1", refreshExpiry: start.addingTimeInterval(1_000), login: "writer"
        )
        let renewed = try await flow(poster, clock).refresh(old)
        let form = try #require(poster.forms.first)
        #expect(form == ["client_id": "test-client", "grant_type": "refresh_token", "refresh_token": "test-refresh-1"])
        #expect(renewed.accessToken == "test-access-2")
        #expect(renewed.refreshToken == "test-refresh-2")
        #expect(renewed.login == "writer")
        #expect(renewed.accessExpiry == start.addingTimeInterval(28800))
    }

    @Test func aBadRefreshTokenAsksToSignInAgain() async {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json(GitHubScript.tokenURL, #"{"error":"bad_refresh_token"}"#)])
        let old = StoredAccount(
            host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1", refreshToken: "test-refresh-1"
        )
        await #expect(throws: CredentialError.signInAgain) { try await flow(poster, clock).refresh(old) }
    }

    @Test func aPassedRefreshExpiryStillAsksGitHub() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json(GitHubScript.tokenURL, GitHubScript.token("test-access-2", refresh: "test-refresh-2"))])
        let old = StoredAccount(
            host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1",
            refreshToken: "test-refresh-1", refreshExpiry: start
        )
        let renewed = try await flow(poster, clock).refresh(old)
        #expect(renewed.accessToken == "test-access-2")
        #expect(poster.urls == [GitHubScript.tokenURL])
    }

    @Test func profileSuggestsTheNoReplyAddress() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json("https://api.github.com/user", #"{"login":"writer","id":42,"name":null}"#)])
        let account = StoredAccount(host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1")
        let (filled, identity) = try await flow(poster, clock).profile(account)
        #expect(filled.login == "writer")
        #expect(identity == GitIdentity(name: "writer", email: "42+writer@users.noreply.github.com"))
        #expect(poster.bearers == ["test-access-1"])
    }

    @Test func profileUsesTheNameWhenThereIsOne() async throws {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json("https://api.github.com/user", #"{"login":"writer","id":42,"name":"Lorem Ipsum"}"#)])
        let account = StoredAccount(host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1")
        let (_, identity) = try await flow(poster, clock).profile(account)
        #expect(identity.name == "Lorem Ipsum")
    }

    @Test func aRefusedTokenIsReported() async {
        let clock = TestClock(start: start)
        let poster = FakePoster([.json("https://api.github.com/user", #"{"message":"Bad credentials"}"#, status: 401)])
        let account = StoredAccount(host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1")
        await #expect(throws: DeviceFlowError.tokenRefused) { try await flow(poster, clock).profile(account) }
    }
}

@Suite struct GitHubInstallationTests {
    private let account = StoredAccount(host: "github.com", kind: .gitHubApp, username: "x-access-token", accessToken: "test-access-1")
    private let repository = GitHubRepository(owner: "writer", name: "lorem-notes")
    private let installations = "https://api.github.com/user/installations?per_page=100&page=1"

    private func flow(_ poster: FakePoster) -> GitHubDeviceFlow {
        GitHubDeviceFlow(clientID: "test-client", poster: poster)
    }

    @Test func installedOnEveryRepositoryOfTheOwner() async throws {
        let poster = FakePoster([.json(installations, #"{"total_count":1,"installations":[{"id":7,"account":{"login":"Writer"},"repository_selection":"all"}]}"#)])
        let access = try await flow(poster).access(account, to: repository)
        #expect(access == .installed)
    }

    @Test func installedOnSelectedRepositories() async throws {
        let poster = FakePoster([
            .json(installations, #"{"total_count":2,"installations":[{"id":3,"account":{"login":"someone"},"repository_selection":"all"},{"id":7,"account":{"login":"writer"},"repository_selection":"selected"}]}"#),
            .json(
                "https://api.github.com/user/installations/7/repositories?per_page=100&page=1",
                #"{"total_count":2,"repositories":[{"full_name":"writer/other"},{"full_name":"writer/Lorem-Notes"}]}"#
            ),
        ])
        let access = try await flow(poster).access(account, to: repository)
        #expect(access == .installed)
    }

    @Test func notInstalledOnThisRepository() async throws {
        let poster = FakePoster([
            .json(installations, #"{"total_count":1,"installations":[{"id":7,"account":{"login":"writer"},"repository_selection":"selected"}]}"#),
            .json(
                "https://api.github.com/user/installations/7/repositories?per_page=100&page=1",
                #"{"total_count":1,"repositories":[{"full_name":"writer/other"}]}"#
            ),
        ])
        let access = try await flow(poster).access(account, to: repository)
        #expect(access == .notInstalled)
    }

    @Test func notInstalledAnywhere() async throws {
        let poster = FakePoster([.json(installations, #"{"total_count":0,"installations":[]}"#)])
        let access = try await flow(poster).access(account, to: repository)
        #expect(access == .notInstalled)
    }

    @Test func installationsWithoutALoginAreSkipped() async throws {
        let poster = FakePoster([
            .json(installations, #"{"total_count":2,"installations":[{"id":3,"account":{"slug":"lorem-enterprise"},"repository_selection":"all"},{"id":4,"repository_selection":"all"}]}"#)
        ])
        let access = try await flow(poster).access(account, to: repository)
        #expect(access == .notInstalled)
    }

    @Test func readsEveryPage() async throws {
        let first = (0..<100).map { #"{"full_name":"writer/note-\#($0)"}"# }.joined(separator: ",")
        let poster = FakePoster([
            .json(installations, #"{"total_count":1,"installations":[{"id":7,"account":{"login":"writer"},"repository_selection":"selected"}]}"#),
            .json("https://api.github.com/user/installations/7/repositories?per_page=100&page=1", #"{"total_count":101,"repositories":["# + first + "]}"),
            .json(
                "https://api.github.com/user/installations/7/repositories?per_page=100&page=2",
                #"{"total_count":101,"repositories":[{"full_name":"writer/lorem-notes"}]}"#
            ),
        ])
        let access = try await flow(poster).access(account, to: repository)
        #expect(access == .installed)
    }

    @Test(arguments: [
        ("https://github.com/writer/lorem-notes.git", "writer", "lorem-notes"),
        ("https://GitHub.com/writer/lorem-notes", "writer", "lorem-notes"),
        ("https://github.com/writer/lorem-notes/", "writer", "lorem-notes"),
    ])
    func repositoryFromRemote(address: String, owner: String, name: String) throws {
        let url = try #require(URL(string: address))
        let parsed = try #require(GitHubRepository(remote: url))
        #expect(parsed.owner == owner)
        #expect(parsed.name == name)
    }

    @Test(arguments: [
        "https://git.example.invalid/writer/lorem-notes.git",
        "https://github.com/writer",
        "https://github.com/writer/lorem/notes",
        "http://github.com/writer/lorem-notes.git",
        "https://github.com/writer/..",
    ])
    func notAGitHubRepository(address: String) throws {
        let url = try #require(URL(string: address))
        #expect(GitHubRepository(remote: url) == nil)
    }
}

@Suite struct GitHubAppTests {
    @Test(arguments: [nil, "", "   ", "placeholder-client-id", "test-client", "YOUR_CLIENT_ID", "Iv1.<client id>"])
    func missingOrPlaceholderClientIDsMeanNoSignIn(clientID: String?) {
        #expect(GitHubApp(clientID: clientID, slug: "ancla-notes") == nil)
    }

    @Test func aRealShapedClientIDEnablesSignIn() throws {
        let app = try #require(GitHubApp(clientID: " Iv23liAbCdEf0123 ", slug: "lorem-app"))
        #expect(app.clientID == "Iv23liAbCdEf0123")
        #expect(app.installationURL == URL(string: "https://github.com/apps/lorem-app/installations/new"))
    }

    @Test func anUnusableSlugLeavesNoInstallationAddress() throws {
        let app = try #require(GitHubApp(clientID: "Iv1.0123456789abcdef", slug: "../x"))
        #expect(app.installationURL == nil)
    }

    @Test func readsTheBundleKeys() throws {
        let present = GitHubApp(info: ["AnclaGitHubClientID": "Iv1.0123456789abcdef", "AnclaGitHubAppSlug": "lorem-app"])
        #expect(present?.clientID == "Iv1.0123456789abcdef")
        #expect(GitHubApp(info: ["AnclaGitHubClientID": "", "AnclaGitHubAppSlug": ""]) == nil)
        #expect(GitHubApp(info: [:]) == nil)
    }

    @Test func theInfoPlistDeclaresTheSignInKeys() throws {
        let plist = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("packaging/Info.plist")
        let info = try #require(NSDictionary(contentsOf: plist) as? [String: Any])
        #expect(info["AnclaGitHubClientID"] as? String != nil)
        #expect(info["AnclaGitHubAppSlug"] as? String != nil)
    }
}
