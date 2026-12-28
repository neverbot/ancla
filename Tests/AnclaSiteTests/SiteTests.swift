import AnclaCore
import Foundation
import Testing
@testable import AnclaSite

@Suite struct PageMetadataTests {
    @Test func readsTitleSectionAndOrder() throws {
        let metadata = try PageMetadata(MarkdownDocument("---\ntitle: \"Links: how\"\nsection: Guide\norder: 3\nx: y\n---\n\nText\n"))
        #expect(metadata == PageMetadata(title: "Links: how", section: .guide, order: 3))
    }

    @Test func singleQuotes() throws {
        let metadata = try PageMetadata(MarkdownDocument("---\ntitle: 'Install'\nsection: Start\norder: 1\n---\n"))
        #expect(metadata.title == "Install")
    }

    @Test func refusesMissingOrInvalidValues() {
        #expect(throws: PageMetadataError.noFrontMatter) { try PageMetadata(MarkdownDocument("# Title\n")) }
        #expect(throws: PageMetadataError.missing(key: "title")) {
            try PageMetadata(MarkdownDocument("---\nsection: Start\norder: 1\n---\n"))
        }
        #expect(throws: PageMetadataError.invalid(key: "section", value: "Misc")) {
            try PageMetadata(MarkdownDocument("---\ntitle: A\nsection: Misc\norder: 1\n---\n"))
        }
        #expect(throws: PageMetadataError.invalid(key: "order", value: "first")) {
            try PageMetadata(MarkdownDocument("---\ntitle: A\nsection: Start\norder: first\n---\n"))
        }
    }
}

@Suite struct SitePathsTests {
    @Test func rewritesMarkdownLinks() {
        #expect(SitePaths.rewrite("other.md", from: "page.md").href == "other.html")
        #expect(SitePaths.rewrite("./other.md#part", from: "page.md").href == "./other.html#part")
        #expect(SitePaths.rewrite("../top.md", from: "guide/page.md").target == "top.md")
        #expect(SitePaths.rewrite("img/a%20b.png", from: "page.md").target == "img/a b.png")
    }

    @Test func keepsOtherLinks() {
        let web = SitePaths.rewrite("https://example.com/a.md", from: "page.md")
        #expect(web.href == "https://example.com/a.md")
        #expect(web.target == nil)
        #expect(SitePaths.rewrite("#part", from: "page.md").target == nil)
        #expect(SitePaths.rewrite("mailto:someone@example.com", from: "page.md").target == nil)
    }

    @Test func relativePaths() {
        #expect(SitePaths.relative("b.html", from: "a.html") == "b.html")
        #expect(SitePaths.relative("b.html", from: "guide/a.html") == "../b.html")
        #expect(SitePaths.relative("guide/b.html", from: "guide/a.html") == "b.html")
        #expect(SitePaths.root(of: "index.html") == "")
        #expect(SitePaths.root(of: "guide/a.html") == "../")
    }
}

@Suite struct SiteBuilderTests {
    static let template = "<title>{{title}}</title><nav>{{index}}</nav><p>{{section}}</p>{{content}}<footer>{{pager}}</footer>"

    static func page(_ title: String, _ section: String, _ order: Int, _ body: String = "") -> String {
        "---\ntitle: \(title)\nsection: \(section)\norder: \(order)\n---\n\n\(body)"
    }

    @Test func ordersPagesBySectionThenOrder() throws {
        let pages = try SiteBuilder.pages([
            ("keys.md", Self.page("Keys", "Reference", 1)),
            ("writing.md", Self.page("Writing", "Guide", 2)),
            ("links.md", Self.page("Links", "Guide", 1)),
            ("index.md", Self.page("Overview", "Start", 0)),
        ])
        #expect(pages.map(\.outputPath) == ["index.html", "links.html", "writing.html", "keys.html"])
    }

    @Test func fillsTheTemplate() throws {
        let files = [
            ("index.md", Self.page("Overview", "Start", 0, "Read [Links](links.md).\n")),
            ("links.md", Self.page("Links & more", "Guide", 1)),
        ]
        let builder = SiteBuilder(template: Self.template, version: "1.2.3", contentFiles: ["index.md", "links.md"])
        let output = try builder.build(try SiteBuilder.pages(files))
        let index = try #require(output["index.html"])
        #expect(index.contains("<title>Overview</title>"))
        #expect(index.contains("<span>v1.2.3</span>"))
        #expect(index.contains("<a href=\"index.html\" aria-current=\"page\">Overview</a>"))
        #expect(index.contains("<p class=\"g\">Guide</p>"))
        #expect(index.contains("<p>Read <a href=\"links.html\">Links</a>.</p>"))
        #expect(index.contains("<footer><span></span>"))
        #expect(index.contains("<a class=\"next\" href=\"links.html\" rel=\"next\"><small>Next</small><span>Links &amp; more</span></a>"))
        let links = try #require(output["links.html"])
        #expect(links.contains("<title>Links &amp; more</title>"))
        #expect(links.contains("<a href=\"index.html\" rel=\"prev\"><small>Previous</small><span>Overview</span></a>"))
    }

    @Test func refusesLinksToMissingFiles() throws {
        let files = [("index.md", Self.page("Overview", "Start", 0, "[Gone](gone.md)\n"))]
        let builder = SiteBuilder(template: Self.template, version: "1", contentFiles: ["index.md"])
        #expect(throws: SiteBuildError.self) { try builder.build(try SiteBuilder.pages(files)) }
    }

    @Test func needsAnIndexPage() throws {
        let files = [("other.md", Self.page("Other", "Start", 0))]
        let builder = SiteBuilder(template: Self.template, version: "1", contentFiles: ["other.md"])
        #expect(throws: SiteBuildError.self) { try builder.build(try SiteBuilder.pages(files)) }
    }

    @Test func fillReplacesOnlyKnownNames() {
        let filled = SiteBuilder.fill("{{a}} {{b}} {{a", ["a": "{{b}}"])
        #expect(filled == "{{b}} {{b}} {{a")
    }

    @Test func drawsDiagramsInBothVariants() throws {
        let html = try DiagramSVG().figure("flowchart LR\n  Write --> Save\n")
        #expect(html.hasPrefix("<figure class=\"diagram\">"))
        #expect(html.contains("<svg class=\"day\" role=\"img\""))
        #expect(html.contains("<svg class=\"night\" role=\"img\""))
        #expect(html.contains(">Write</text>"))
        #expect(throws: DiagramSVGError.self) { try DiagramSVG().figure("flowchrt LR\n  A --> B\n") }
    }
}

@Suite struct SiteOutputTests {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("site-output-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func read(_ path: String) -> String? {
        try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func write(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test func replacesThePreviousBuild() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let output = SiteOutput(folder: root)
        try output.write(["index.html": Data("one".utf8), "old/page.html": Data("old".utf8)])
        #expect(read(".site-files") == "index.html\nold/page.html\n")
        try output.write(["index.html": Data("two".utf8)])
        #expect(read("index.html") == "two")
        #expect(read("old/page.html") == nil)
        let oldFolderExists = FileManager.default.fileExists(atPath: root.appendingPathComponent("old").path)
        #expect(oldFolderExists == false)
        #expect(read(".site-files") == "index.html\n")
    }

    @Test func refusesFilesItDidNotWrite() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("mine.txt", "keep")
        let output = SiteOutput(folder: root)
        #expect(throws: SiteOutputError.self) { try output.write(["index.html": Data()]) }
        #expect(read("mine.txt") == "keep")
        #expect(read("index.html") == nil)
    }

    @Test func leavesThePathsToLeaveAlone() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write("private/notes.md", "keep")
        let output = SiteOutput(folder: root, leave: ["private/"])
        try output.write(["index.html": Data("x".utf8)])
        #expect(read("private/notes.md") == "keep")
        #expect(throws: SiteOutputError.self) { try output.write(["private/index.html": Data()]) }
        try output.clean()
        #expect(read("index.html") == nil)
        #expect(read(".site-files") == nil)
        #expect(read("private/notes.md") == "keep")
    }

    @Test func refusesAManifestThatLeavesTheFolder() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        try write(".site-files", "../outside.txt\n")
        let output = SiteOutput(folder: root)
        #expect(throws: SiteOutputError.self) { try output.write([:]) }
    }
}
