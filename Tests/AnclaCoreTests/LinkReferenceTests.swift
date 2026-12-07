import Testing
@testable import AnclaCore

@Suite struct LinkReferenceTests {
    @Test(arguments: [
        ("https://example.com/a#b", LinkReference.external("https://example.com/a#b")),
        ("mailto:someone@example.com", .external("mailto:someone@example.com")),
        ("//example.com/x", .external("//example.com/x")),
        ("./notes/a.md", .local(path: "./notes/a.md", fragment: nil)),
        ("a.md#Some-Part", .local(path: "a.md", fragment: "Some-Part")),
        ("#top", .local(path: "", fragment: "top")),
        ("<./with space.md>", .local(path: "./with space.md", fragment: nil)),
        ("with%20space.md", .local(path: "with space.md", fragment: nil)),
        ("a\\(1\\).md", .local(path: "a(1).md", fragment: nil)),
        ("page.md?plain=1#L3", .local(path: "page.md", fragment: "L3")),
        ("caf%C3%A9.md#r%C3%A9sum%C3%A9", .local(path: "café.md", fragment: "résumé")),
        ("", .local(path: "", fragment: nil)),
        ("<>", .local(path: "", fragment: nil)),
        ("a&amp;b.md", .local(path: "a&amp;b.md", fragment: nil)),
        ("a.md#\u{301}x", .local(path: "a.md", fragment: "\u{301}x")),
        ("a.md?\u{301}q", .local(path: "a.md", fragment: nil)),
    ])
    func destinations(raw: String, expected: LinkReference) {
        #expect(LinkReference(destination: raw) == expected)
    }

    @Test(arguments: [
        (" a&amp;b.md ", LinkReference.local(path: "a&b.md", fragment: nil)),
        ("a\\(1\\).md", .local(path: "a\\(1\\).md", fragment: nil)),
        ("&#35;top", .local(path: "", fragment: "top")),
        ("x&#x2E;md&quot;", .local(path: "x.md\"", fragment: nil)),
        ("a%20b.png", .local(path: "a b.png", fragment: nil)),
        ("&lt;a.md&gt;", .local(path: "<a.md>", fragment: nil)),
        ("&unknown;.md", .local(path: "&unknown;.md", fragment: nil)),
        ("HTTPS://example.com", .external("HTTPS://example.com")),
    ])
    func htmlAttributes(raw: String, expected: LinkReference) {
        #expect(LinkReference(htmlAttribute: raw) == expected)
    }
}
