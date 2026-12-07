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
}
