import AnclaCore
import AnclaEditor
import Testing

@Suite struct ImageSourceTests {
    @Test func onlyLocalRasterFiles() {
        let png = ImageSource.loadablePath(.file(path: "img/a.png"))
        let jpe = ImageSource.loadablePath(.file(path: "img/a.JPE"))
        let svg = ImageSource.loadablePath(.file(path: "img/a.svg"))
        let remote = ImageSource.loadablePath(.external("https://example.org/a.png"))
        let wrongCase = ImageSource.loadablePath(.caseMismatch(written: "A.png", actual: "a.png"))
        #expect(png == "img/a.png")
        #expect(jpe == "img/a.JPE")
        #expect(svg == nil)
        #expect(remote == nil)
        #expect(wrongCase == nil)
    }

    @Test func refusesNamesWithoutARasterExtension() {
        let bare = ImageSource.loadablePath(.file(path: "img/png"))
        let note = ImageSource.loadablePath(.note(path: "a.md", fragment: nil))
        let missing = ImageSource.loadablePath(.missing(path: "img/b.png"))
        let heic = ImageSource.loadablePath(.file(path: "photo.HEIC"))
        #expect(bare == nil)
        #expect(note == nil)
        #expect(missing == nil)
        #expect(heic == "photo.HEIC")
    }
}
