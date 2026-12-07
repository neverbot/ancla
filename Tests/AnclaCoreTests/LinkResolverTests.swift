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

    @Test func aFolderMatchingOnlyIgnoringCaseOpensItsReadme() {
        #expect(resolve("../GUIDES/") == .caseMismatch(written: "GUIDES/", actual: "guides/README.md"))
        #expect(resolve("../Guides") == .caseMismatch(written: "Guides", actual: "guides/README.md"))
        #expect(resolve("../BARE") == .caseMismatch(written: "BARE", actual: "bare"))
        #expect(resolve("Guides", from: "readme.md", kind: .wiki) == .caseMismatch(written: "Guides", actual: "guides/README.md"))
    }

    @Test func wikiEmbedsFindOtherFilesByName() {
        #expect(resolve("shot.png", from: "readme.md", kind: .wikiEmbed) == .file(path: "guides/img/shot.png"))
        #expect(resolve("Shot.PNG", from: "readme.md", kind: .wikiEmbed) == .file(path: "guides/img/shot.png"))
        #expect(resolve("unique name", from: "readme.md", kind: .wikiEmbed) == .note(path: "solo/Unique Name.md", fragment: nil))
        #expect(resolve("shot.png", from: "readme.md", kind: .wiki) == .missing(path: "shot.png"))
        #expect(resolve("other.png", from: "readme.md", kind: .wikiEmbed) == .missing(path: "other.png"))
        let twice = LinkResolver(snapshot: RepositorySnapshot(files: ["a/x.png", "b/x.png", "n.md"], directories: []))
        let link = Link(kind: .wikiEmbed, destination: "x.png", range: ByteRange(0, 0))
        #expect(twice.resolve(link, from: "n.md") == .ambiguous(["a/x.png", "b/x.png"]))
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

    @Test func aSlashBeforeACombiningMarkStillSeparates() {
        #expect(resolve("../\u{301}evil.md", from: "readme.md") == .outsideRepository)
        #expect(resolve("..%2F%CC%81evil.md", from: "readme.md") == .outsideRepository)
        #expect(resolve("../../\u{301}evil.md") == .outsideRepository)
        #expect(resolve("/\u{301}etc") == .missing(path: "\u{301}etc"))
        #expect(resolve("%2F%CC%81etc") == .missing(path: "\u{301}etc"))
    }

    @Test func noResolvedPathClimbsOrStartsAtTheFilesystemRoot() {
        let destinations = ["../\u{301}x.md", "/\u{301}x.md", "./\u{301}x/../y.md", "..%2F%CC%81x", "a/./\u{301}/b.md",
                            "/\u{301}/../x.md", "x/..\u{301}/y.md", "IMG/../../\u{301}x.md"]
        var offending: [String] = []
        for destination in destinations {
            for kind in [Link.Kind.inline, .wiki] {
                for note in ["readme.md", "guides/setup.md"] {
                    for path in Self.paths(in: resolve(destination, from: note, kind: kind)) where !Self.isSafe(path) {
                        offending.append(path)
                    }
                }
            }
        }
        #expect(offending == [])
    }

    static func paths(in resolution: LinkResolution) -> [String] {
        switch resolution {
        case .external, .outsideRepository: return []
        case .note(let path, _), .file(let path), .directory(let path), .missing(let path): return [path]
        case .caseMismatch(let written, let actual): return [written, actual]
        case .ambiguous(let paths): return paths
        }
    }

    static func isSafe(_ path: String) -> Bool {
        let scalars = Array(path.unicodeScalars)
        if scalars.first == "/" { return false }
        let components = scalars.split(separator: "/", omittingEmptySubsequences: false)
        return !components.contains { $0.elementsEqual([".", "."]) || $0.elementsEqual(["."]) }
    }

    @Test func nulIsFoundEvenInsideACombinedCharacter() {
        let resolver = LinkResolver(snapshot: RepositorySnapshot(files: ["guides/a\u{0}\u{301}.md"], directories: []))
        let link = Link(kind: .inline, destination: "a%00%CC%81.md", range: ByteRange(0, 0))
        #expect(resolver.resolve(link, from: "guides/setup.md") == .missing(path: "guides/a\u{0}\u{301}.md"))
        let wiki = Link(kind: .wiki, destination: "a\u{0}\u{301}", range: ByteRange(0, 0))
        #expect(resolver.resolve(wiki, from: "guides/setup.md") == .missing(path: "a\u{0}\u{301}"))
    }

    @Test func wikiTargetsStayInsideTheRepository() {
        #expect(resolve("../../x", kind: .wiki) == .outsideRepository)
        #expect(resolve("../../../etc/passwd", kind: .wiki) == .outsideRepository)
        #expect(resolve("..", from: "readme.md", kind: .wiki) == .outsideRepository)
        #expect(resolve("../\u{301}notes", from: "readme.md", kind: .wiki) == .outsideRepository)
    }

    @Test func wikiPathsAreNotLookedUpByName() {
        #expect(resolve("nonexistent/notes", kind: .wiki) == .missing(path: "guides/nonexistent/notes"))
        #expect(resolve("Tools/Notes", kind: .wiki) == .caseMismatch(written: "Tools/Notes.md", actual: "tools/notes.md"))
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
