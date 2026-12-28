import Testing
@testable import AnclaCore

@Suite struct HeadingSluggerTests {
    @Test(arguments: [
        ("Hello World", "hello-world"),
        ("¿Qué tal?", "qué-tal"),
        ("A & B", "a--b"),
        ("C++ / Swift_6", "c--swift_6"),
        ("Rocket 🚀 launch", "rocket--launch"),
        ("  padded  ", "--padded--"),
        ("Ünïcödé Straße", "ünïcödé-straße"),
        ("①½ ²", "-"),
        ("a‿b", "a‿b"),
        ("Ⓐ", "ⓐ"),
        ("ΟΔΟΣ", "οδος"),
        ("ΟΣ ΟΔΟΣ", "ος-οδος"),
        ("ΟΔΟ\u{301}Σ", "οδο\u{301}ς"),
        ("ΑΣ’Β", "ασβ"),
        ("ΑΣ’", "ας"),
        ("Α.Σ", "ας"),
        ("ⒶΣ", "ⓐς"),
        ("Σ", "σ"),
        ("İstanbul", "i\u{307}stanbul"),
        ("❤️", "\u{FE0F}"),
        ("👨\u{200D}👩\u{200D}👧", ""),
        ("a\u{00A0}b", "ab"),
        ("a\u{3000}b", "ab"),
        ("", ""),
    ])
    func slugs(title: String, slug: String) {
        #expect(HeadingSlugger.baseSlug(title) == slug)
    }

    @Test func repeatsAreNumbered() {
        var slugger = HeadingSlugger()
        let slugs = ["Intro", "Intro", "Intro", "Intro 1"].map { slugger.slug($0) }
        #expect(slugs == ["intro", "intro-1", "intro-2", "intro-1-1"])
    }

    @Test func emptyTitlesRepeat() {
        var slugger = HeadingSlugger()
        let slugs = ["", ""].map { slugger.slug($0) }
        #expect(slugs == ["", "-1"])
    }

    @Test func numberedSlugsCollideWithLaterTitles() {
        var slugger = HeadingSlugger()
        let slugs = ["a", "a-1", "a"].map { slugger.slug($0) }
        #expect(slugs == ["a", "a-1", "a-2"])
    }

    @Test func canonicallyEquivalentTitlesStayDistinct() {
        var slugger = HeadingSlugger()
        let composed = slugger.slug("\u{e9}")
        let decomposed = slugger.slug("e\u{301}")
        #expect(composed == "\u{e9}")
        #expect(decomposed == "e\u{301}")
    }

    @Test func removedScalars() {
        #expect(HeadingSlugger.isRemovedFromSlug("!"))
        #expect(!HeadingSlugger.isRemovedFromSlug("-"))
        #expect(!HeadingSlugger.isRemovedFromSlug("_"))
        #expect(!HeadingSlugger.isRemovedFromSlug(" "))
        #expect(HeadingSlugger.isRemovedFromSlug("²"))
        #expect(!HeadingSlugger.isRemovedFromSlug("‿"))
        #expect(HeadingSlugger.isRemovedFromSlug("\u{E000}"))
    }
}
