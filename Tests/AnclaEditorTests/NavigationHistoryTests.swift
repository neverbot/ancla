import AnclaEditor
import Testing

@Suite struct NavigationHistoryTests {
    let a = NoteLocation(path: "a.md", selection: 0, scrollOffset: 0)
    let b = NoteLocation(path: "b.md", selection: 5, scrollOffset: 2)
    let c = NoteLocation(path: "c.md", selection: 0, scrollOffset: 0)

    @Test func backAndForward() {
        var history = NavigationHistory()
        history.leave(a)
        history.leave(b)
        let back = history.back(from: c)
        let forward = history.forward(from: b)
        #expect(back == b)
        #expect(forward == c)
        #expect(history.canGoBack)
    }

    @Test func removedPathsLeaveBothDirections() {
        var history = NavigationHistory()
        let inside = NoteLocation(path: "gone/deep.md", selection: 0, scrollOffset: 0)
        history.leave(a)
        history.leave(b)
        history.leave(inside)
        history.leave(c)
        _ = history.back(from: a)
        // Behind: a, b, gone/deep; ahead: a.
        history.removePaths { $0 == "b.md" || $0.hasPrefix("gone/") }
        let count = history.backCount
        #expect(count == 1)
        let back = history.back(from: c)
        #expect(back == a)
        let forwardOne = history.forward(from: a)
        let forwardTwo = history.forward(from: c)
        #expect(forwardOne == c)
        #expect(forwardTwo == a)
        let more = history.canGoForward
        #expect(!more)
    }

    @Test func movedPathsFollowARename() {
        var history = NavigationHistory()
        history.leave(a)
        history.leave(b)
        history.movePaths { $0 == "a.md" ? "z.md" : $0 }
        let back = history.back(from: c)
        let older = history.back(from: b)
        #expect(back == b)
        #expect(older?.path == "z.md")
        #expect(older?.selection == 0)
    }

    @Test func emptyHistoryGoesNowhere() {
        var history = NavigationHistory()
        let back = history.back(from: a)
        let forward = history.forward(from: a)
        #expect(back == nil)
        #expect(forward == nil)
        #expect(!history.canGoBack)
        #expect(!history.canGoForward)
    }

    @Test func visitingClearsForward() {
        var history = NavigationHistory()
        history.leave(a)
        _ = history.back(from: b)
        let couldGoForward = history.canGoForward
        history.leave(a)
        #expect(couldGoForward)
        #expect(!history.canGoForward)
    }

    @Test func keepsAtMostOneHundred() {
        var history = NavigationHistory()
        for i in 0..<150 { history.leave(NoteLocation(path: "\(i).md", selection: 0, scrollOffset: 0)) }
        let count = history.backCount
        #expect(count == 100)
        let newest = history.back(from: a)
        #expect(newest?.path == "149.md")
    }
}
