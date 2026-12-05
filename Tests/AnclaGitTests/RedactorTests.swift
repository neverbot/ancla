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
