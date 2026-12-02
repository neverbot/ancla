import Testing
@testable import AnclaCore

@Suite struct LinkResolverTests {
    let resolver = LinkResolver(snapshot: RepositorySnapshot(
        files: ["readme.md", "guides/setup.md", "guides/README.md", "guides/img/shot.png",
                "tools/notes.md", "archive/notes.md", "solo/Unique Name.md"],
        directories: ["bare"]))

    func resolve(_ destination: String, from note: String = "guides/setup.md", kind: Link.Kind = .inline) -> LinkResolution {
        resolver.resolve(Link(kind: kind, destination: destination, range: ByteRange(0, 0)), from: note)
    }

    @Test func relativePaths() {
        #expect(resolve("./img/shot.png") == .file(path: "guides/img/shot.png"))
        #expect(resolve("../readme.md#intro") == .note(path: "readme.md", fragment: "intro"))
        #expect(resolve("/tools/notes.md") == .note(path: "tools/notes.md", fragment: nil))
    }

    @Test func sameNoteAnchors() {
        #expect(resolve("#part") == .note(path: "guides/setup.md", fragment: "part"))
    }

    @Test func emptyFragmentsMeanNoFragment() {
        #expect(resolve("../readme.md#") == .note(path: "readme.md", fragment: nil))
        #expect(resolve("#") == .note(path: "guides/setup.md", fragment: nil))
    }

    @Test func foldersOpenTheirReadme() {
        #expect(resolve("../guides/") == .note(path: "guides/README.md", fragment: nil))
        #expect(resolve("../bare") == .directory(path: "bare"))
        #expect(resolve("../") == .note(path: "readme.md", fragment: nil))
    }

    @Test func trailingSlashAfterAFileIsMissing() {
        #expect(resolve("../readme.md/") == .missing(path: "readme.md/"))
    }

    @Test func problems() {
        #expect(resolve("missing.md") == .missing(path: "guides/missing.md"))
        #expect(resolve("../../outside.md") == .outsideRepository)
        #expect(resolve("./IMG/shot.png") == .caseMismatch(written: "guides/IMG/shot.png", actual: "guides/img/shot.png"))
    }

    @Test func decodedPathsStayInsideTheRepository() {
        #expect(resolve("%2E%2E/%2E%2E/x.md") == .outsideRepository)
        #expect(resolve("%2Freadme.md") == .note(path: "readme.md", fragment: nil))
        #expect(resolve("%2F%2Freadme.md") == .note(path: "readme.md", fragment: nil))
        #expect(resolve("/../readme.md") == .outsideRepository)
        #expect(resolve("..%5C..%5Cx.md") == .missing(path: "guides/..\\..\\x.md"))
    }

    @Test func pathsWithNulAreMissing() {
        #expect(resolve("a%00b.md") == .missing(path: "guides/a\u{0}b.md"))
    }

    @Test func pathsKeepTheirSpellingOnDisk() {
        let decomposed = "cafe\u{301}.md"
        let resolver = LinkResolver(snapshot: RepositorySnapshot(files: [decomposed], directories: []))
        let link = Link(kind: .inline, destination: "caf%C3%A9.md", range: ByteRange(0, 0))
        let resolution = resolver.resolve(link, from: "readme.md")
        var resolved = ""
        if case .note(let path, _) = resolution { resolved = path }
        let resolvedScalars = Array(resolved.unicodeScalars)
        let expectedScalars = Array(decomposed.unicodeScalars)
        #expect(resolvedScalars == expectedScalars)
    }

    @Test func externalLinksStayExternal() {
        #expect(resolve("https://example.com") == .external("https://example.com"))
    }

    @Test func wikiLinksByPathOrByName() {
        #expect(resolve("setup", kind: .wiki) == .note(path: "guides/setup.md", fragment: nil))
        #expect(resolve("tools/notes#Part", kind: .wiki) == .note(path: "tools/notes.md", fragment: "Part"))
        #expect(resolve("unique name", kind: .wiki) == .note(path: "solo/Unique Name.md", fragment: nil))
        #expect(resolve("notes", kind: .wiki) == .ambiguous(["archive/notes.md", "tools/notes.md"]))
        #expect(resolve("nothing", kind: .wiki) == .missing(path: "nothing"))
        #expect(resolve("setup#", kind: .wiki) == .note(path: "guides/setup.md", fragment: nil))
    }
}
