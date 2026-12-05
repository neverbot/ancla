import AnclaGit
import Foundation
import Testing

@Suite struct StoredAccountTests {
    private let account = StoredAccount(
        host: "github.com",
        kind: .gitHubApp,
        username: "x-access-token",
        accessToken: "test-token-1",
        accessExpiry: Date(timeIntervalSince1970: 1_000_000.5),
        refreshToken: "test-refresh-1",
        refreshExpiry: Date(timeIntervalSince1970: 2_000_000),
        login: "writer"
    )

    @Test func roundTripsThroughJSON() throws {
        let decoded = try StoredAccount(encoded: account.encoded())
        #expect(decoded == account)
    }

    @Test func tokenAccountRoundTripsWithoutOptionalFields() throws {
        let token = StoredAccount(host: "git.example.invalid", kind: .token, username: "lorem", accessToken: "test-token-2")
        let decoded = try StoredAccount(encoded: token.encoded())
        #expect(decoded == token)
        #expect(decoded.accessExpiry == nil)
        #expect(decoded.refreshToken == nil)
    }

    @Test func unreadableDataIsReportedWithoutItsContent() {
        let data = Data("{\"accessToken\":\"test-token-3\"".utf8)
        #expect(throws: CredentialError.unreadableAccount) { try StoredAccount(encoded: data) }
    }

    @Test(arguments: [
        ("github.com", nil, "x-access-token"),
        ("GitHub.com", "lorem", "x-access-token"),
        ("gitlab.com", nil, "oauth2"),
        ("git.example.invalid", "lorem", "lorem"),
        ("git.example.invalid", nil, nil),
        ("git.example.invalid", "", nil),
    ] as [(String, String?, String?)])
    func defaultUsername(host: String, urlUsername: String?, expected: String?) {
        #expect(StoredAccount.defaultUsername(host: host, urlUsername: urlUsername) == expected)
    }

    @Test func credentialCarriesUsernameAndAccessToken() {
        let credential = account.credential
        #expect(credential.username == "x-access-token")
        #expect(credential.secret == "test-token-1")
    }

    @Test func descriptionsNeverShowSecrets() {
        var dumped = ""
        dump(account, to: &dumped)
        var dumpedCredential = ""
        dump(account.credential, to: &dumpedCredential)
        let credentialChildren = Mirror(reflecting: account.credential).children.map { "\($0.label ?? ""): \($0.value)" }
        let texts = [
            String(describing: account), String(reflecting: account), "\(account)", dumped, dumpedCredential,
            String(describing: account.credential), String(reflecting: account.credential),
        ] + credentialChildren
        for text in texts {
            let showsAccess = text.contains("test-token-1")
            let showsRefresh = text.contains("test-refresh-1")
            #expect(showsAccess == false)
            #expect(showsRefresh == false)
        }
        let showsHost = String(describing: account).contains("github.com")
        #expect(showsHost)
    }
}
