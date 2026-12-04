import AnclaCore
import AnclaEditor
import Foundation
import Testing

@Suite struct BackgroundRendererTests {
    func index() -> RepositoryIndex {
        let snapshot = RepositorySnapshot(files: ["a.md", "b.md"], directories: [])
        return RepositoryIndex.build(snapshot: snapshot) { path in Data((path == "b.md" ? "# B\n" : "").utf8) }
    }

    @Test func rendersPlanAndLinkChecks() async {
        let renderer = BackgroundRenderer()
        let request = RenderRequest(version: 1, text: "[b](b.md) [c](c.md)\n", notePath: "a.md", index: index(),
                                    hidesHeadingMarkers: true)
        renderer.announce(1)
        let rendering = await renderer.render(request)
        let problems = rendering?.linkChecks.map { $0?.problem }
        #expect(problems == [nil, .missing])
        #expect(rendering?.utf16Length == 20)
    }

    @Test func checksAnchorsOfTheNoteAgainstItsCurrentText() async {
        let renderer = BackgroundRenderer()
        let text = "# Typed just now\n\n[here](#typed-just-now) [there](#elsewhere)\n"
        let request = RenderRequest(version: 1, text: text, notePath: "a.md", index: index(), hidesHeadingMarkers: true)
        let rendering = await renderer.render(request)
        let problems = rendering?.linkChecks.map { $0?.problem }
        #expect(problems == [nil, .missingAnchor])
    }

    @Test func noChecksWithoutAnIndex() async {
        let renderer = BackgroundRenderer()
        let request = RenderRequest(version: 1, text: "[b](b.md)\n", notePath: "a.md", index: nil,
                                    hidesHeadingMarkers: false)
        let rendering = await renderer.render(request)
        let checks = rendering?.linkChecks.count
        let missing = rendering?.linkChecks.first ?? nil
        #expect(checks == 1)
        #expect(missing == nil)
    }

    @Test func skipsOutdatedRequests() async {
        let renderer = BackgroundRenderer()
        renderer.announce(3)
        let old = await renderer.render(RenderRequest(version: 2, text: "x", notePath: "a.md", index: nil,
                                                      hidesHeadingMarkers: true))
        let current = await renderer.render(RenderRequest(version: 3, text: "x", notePath: "a.md", index: nil,
                                                          hidesHeadingMarkers: true))
        #expect(old == nil)
        #expect(current != nil)
    }
}
