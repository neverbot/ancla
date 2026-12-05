import AnclaGit
import Testing

@Suite struct RedactorTests {
    @Test(arguments: [
        ("fetch https://user:test-secret@host/x.git failed", "fetch https://<redacted>@host/x.git failed"),
        ("Authorization: Basic dXNlcjpwYXNz", "Authorization: <redacted>"),
        ("refresh_token=abc123&grant_type=refresh_token", "refresh_token=<redacted>&grant_type=refresh_token"),
        ("access_token=test-token-1", "access_token=<redacted>"),
        ("device_code=abc&client_id=x", "device_code=<redacted>&client_id=x"),
        ("{\"access_token\": \"test-token-1\"}", "{\"access_token\":\"<redacted>\"}"),
        ("sent Bearer test-token-1 to host", "sent Bearer <redacted> to host"),
        ("plain words stay", "plain words stay"),
        ("token authentication failed", "token authentication failed"),
        ("Basic authentication is required", "Basic authentication is required"),
        ("Bearer AbCdEfGhIj", "Bearer <redacted>"),
        ("Bearer ABCDEFGHIJ", "Bearer <redacted>"),
        ("bearer abc123", "bearer <redacted>"),
        ("token expired.", "token expired."),
        ("Token abc123def.", "Token <redacted>."),
        ("https://u:p@ss@host/x.git", "https://<redacted>@host/x.git"),
        ("https://host/x.git?from=a@b", "https://host/x.git?from=a@b"),
        ("{\"token\": \"abc\", \"password\":\"hunter-2\"}", "{\"token\":\"<redacted>\", \"password\":\"<redacted>\"}"),
        ("password=hunter-2&user=x", "password=<redacted>&user=x"),
    ])
    func redacts(input: String, expected: String) {
        #expect(Redactor.redact(input) == expected)
    }

    @Test func tokenShapesAreRemoved() {
        let shaped = "token " + "ghu_" + String(repeating: "A", count: 36)
        let redacted = Redactor.redact(shaped)
        let leaked = redacted.contains("AAAA")
        #expect(leaked == false)
    }

    @Test(arguments: ["ghp_", "gho_", "ghs_", "ghr_", "github_pat_", "glpat-"])
    func tokenShapesAreRemovedInsideText(prefix: String) {
        let shaped = "failed with " + prefix + String(repeating: "B", count: 24) + " here"
        let redacted = Redactor.redact(shaped)
        #expect(redacted == "failed with <redacted> here")
    }

    @Test func tokenShapesAreRemovedAfterOtherWordCharacters() {
        let shaped = "key_" + "ghu_" + String(repeating: "C", count: 24)
        let redacted = Redactor.redact(shaped)
        #expect(redacted == "key_<redacted>")
    }

    @Test func knownSecretsAreRemovedWherever() {
        let redacted = Redactor.redact("sent test-secret-7 twice: xtest-secret-7y", secrets: ["test-secret-7", ""])
        #expect(redacted == "sent <redacted> twice: x<redacted>y")
    }

    @Test func knownSecretsAreRemovedWhenPercentEncoded() {
        let redacted = Redactor.redact("https://h/x?k=test%2Fsecret%201", secrets: ["test/secret 1"])
        #expect(redacted == "https://h/x?k=<redacted>")
    }

    @Test func idempotent() {
        let once = Redactor.redact("https://a:b@h/x")
        #expect(Redactor.redact(once) == once)
    }

    @Test func idempotentForEveryShape() {
        let input = "Authorization: Bearer x1y2z3w4 https://u:p@h/x access_token=abc Basic QWxhZGRpbjpvcGVu"
        let once = Redactor.redact(input)
        #expect(Redactor.redact(once) == once)
    }
}
