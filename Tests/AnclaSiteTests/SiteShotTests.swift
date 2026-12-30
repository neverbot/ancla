import Foundation
import Testing
@testable import AnclaSite

@Suite struct SiteShotTests {
    /// The start of a PNG: its signature and the header chunk with `width` and `height`, enough for the size.
    static func png(_ width: Int, _ height: Int) -> Data {
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13]
        bytes += Array("IHDR".utf8)
        for value in [width, height] {
            bytes += [UInt8(value >> 24 & 0xFF), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)]
        }
        return Data(bytes + [8, 6, 0, 0, 0])
    }

    static let template = "<main>{{content}}</main>"

    static func page(_ body: String) -> String {
        "---\ntitle: Overview\nsection: Start\norder: 0\n---\n\n\(body)"
    }

    @Test func readsThePNGSize() {
        let size = SiteShot.pngSize(Self.png(1800, 1120))
        #expect(size?.width == 1800)
        #expect(size?.height == 1120)
        #expect(SiteShot.pngSize(Data("not a picture at all, longer".utf8)) == nil)
    }

    @Test func pairsNightShotsWithTheirDayShots() throws {
        let shots = try SiteShot.shots([
            "note.png": Self.png(1800, 1120), "note-night.png": Self.png(1800, 1120), "menu.png": Self.png(600, 400),
        ])
        #expect(shots.keys.sorted() == ["menu.png", "note.png"])
        #expect(shots["note.png"]?.hasNight == true)
        #expect(shots["menu.png"]?.hasNight == false)
    }

    @Test func refusesANightShotOfAnotherSize() {
        #expect(throws: SiteBuildError.self) {
            try SiteShot.shots(["note.png": Self.png(1800, 1120), "note-night.png": Self.png(1800, 1000)])
        }
    }

    @Test func wideFigureWithItsNightVersion() throws {
        let shots = try SiteShot.shots(["note.png": Self.png(1800, 1120), "note-night.png": Self.png(1800, 1120)])
        let builder = SiteBuilder(template: Self.template, version: "1", contentFiles: ["index.md"], shots: shots)
        let built = try builder.site(try SiteBuilder.pages([
            ("index.md", Self.page("A note.\n\n![A note on the page](shots/note.png)\n")),
        ]))
        let html = try #require(built.pages["index.html"])
        let figure = "<figure class=\"shot wide\"><picture><source srcset=\"assets/shots/note-night.png\" "
            + "media=\"(prefers-color-scheme: dark)\"><img src=\"assets/shots/note.png\" alt=\"A note on the page\" "
            + "width=\"900\" height=\"560\" loading=\"lazy\" decoding=\"async\"></picture></figure>"
        #expect(html.contains(figure))
        #expect(!html.contains("<p><img"))
        #expect(built.shots.map(\.name) == ["note.png"])
    }

    @Test func detailFigureWithoutANightVersion() throws {
        let shots = try SiteShot.shots(["menu.png": Self.png(640, 400)])
        let builder = SiteBuilder(template: Self.template, version: "1", contentFiles: ["index.md"], shots: shots)
        let html = try #require(try builder.build(try SiteBuilder.pages([
            ("index.md", Self.page("![The menu](shots/menu.png)\n")),
        ]))["index.html"])
        let figure = "<figure class=\"shot detail\"><img src=\"assets/shots/menu.png\" alt=\"The menu\" width=\"320\" "
            + "height=\"200\" loading=\"lazy\" decoding=\"async\"></figure>"
        #expect(html.contains(figure))
        #expect(!html.contains("<picture>"))
    }

    @Test func aShotWiderThanTheColumnIsWide() {
        let wide = SiteShot(name: "a.png", pixelWidth: (SiteShot.wideAbove + 1) * 2, pixelHeight: 10, hasNight: false)
        let detail = SiteShot(name: "b.png", pixelWidth: SiteShot.wideAbove * 2, pixelHeight: 10, hasNight: false)
        #expect(wide.isWide)
        #expect(!detail.isWide)
    }

    @Test func refusesAShotInsideText() throws {
        let shots = try SiteShot.shots(["menu.png": Self.png(640, 400)])
        let builder = SiteBuilder(template: Self.template, version: "1", contentFiles: ["index.md"], shots: shots)
        let pages = try SiteBuilder.pages([("index.md", Self.page("See ![the menu](shots/menu.png) here.\n"))])
        #expect(throws: SiteBuildError.self) { try builder.build(pages) }
    }

    @Test func refusesAMissingShot() throws {
        let builder = SiteBuilder(template: Self.template, version: "1", contentFiles: ["index.md"])
        let pages = try SiteBuilder.pages([("index.md", Self.page("![Gone](shots/gone.png)\n"))])
        #expect(throws: SiteBuildError.self) { try builder.build(pages) }
    }

    @Test func copiesTheShotsThePagesShowAndTheReadmePictures() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory.appendingPathComponent("site-shots-\(UUID().uuidString)")
        defer { try? fileManager.removeItem(at: root) }
        let site = root.appendingPathComponent("site")
        let shots = root.appendingPathComponent("shots")
        for folder in ["site/content", "site/static", "shots"] {
            try fileManager.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data(Self.template.utf8).write(to: site.appendingPathComponent("template.html"))
        try Data(Self.page("![A note](shots/note.png)\n").utf8).write(to: site.appendingPathComponent("content/index.md"))
        try Self.png(1800, 1120).write(to: shots.appendingPathComponent("note.png"))
        try Self.png(1800, 1120).write(to: shots.appendingPathComponent("note-night.png"))
        try Self.png(600, 400).write(to: shots.appendingPathComponent("unused.png"))
        try Self.png(600, 400).write(to: shots.appendingPathComponent("readme-window.png"))
        let files = try SiteCommand.build(site: site, version: "1", fonts: [], fontLicence: nil, shots: shots)
        let copied = files.keys.filter { $0.hasPrefix("assets/shots/") }.sorted()
        #expect(copied == ["assets/shots/note-night.png", "assets/shots/note.png", "assets/shots/readme-window.png"])
    }
}
