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
    ])
    func slugs(title: String, slug: String) {
        #expect(HeadingSlugger.baseSlug(title) == slug)
    }

    @Test func repeatsAreNumbered() {
        var slugger = HeadingSlugger()
        let slugs = ["Intro", "Intro", "Intro", "Intro 1"].map { slugger.slug($0) }
        #expect(slugs == ["intro", "intro-1", "intro-2", "intro-1-1"])
    }
}
