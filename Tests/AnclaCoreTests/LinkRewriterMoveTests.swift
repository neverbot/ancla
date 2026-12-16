import AnclaCore
import Foundation
import Testing

@Suite struct LinkRewriterMoveTests {
    /// The text of `note` at `notePath` after `items` (old path, new path) move, and the number of destinations
    /// changed.
    private func rewrite(
        _ note: String, at notePath: String, _ items: [(String, String)], readmeOf: String? = nil
    ) -> (String, Int) {
        let move = LinkRewriter.Move(items.map { LinkRewriter.Move.Item(path: $0.0, newPath: $0.1, readmeOf: readmeOf) })
        guard let result = LinkRewriter.rewrite(Data(note.utf8), notePath: notePath, move: move) else {
            return ("<not UTF-8>", -1)
        }
        return (String(decoding: result.bytes, as: UTF8.self), result.changes)
    }

    @Test func linksToAMovedNoteFollowIt() {
        let note = "[a](garden/beans.md) [b](./garden/beans.md#sowing) [c](/garden/beans.md?x=1) [d](other.md)\n"
        let (text, count) = rewrite(note, at: "readme.md", [("garden/beans.md", "archive/old/beans.md")])
        #expect(text == "[a](archive/old/beans.md) [b](./archive/old/beans.md#sowing) [c](/archive/old/beans.md?x=1) [d](other.md)\n")
        #expect(count == 3)
    }

    @Test func aNewLetterCaseReachesTheLinks() {
        let items = [("garden/beans.md", "garden/Beans.md"), ("garden/beans", "garden/Beans")]
        let (outside, count) = rewrite("[a](garden/beans.md) [b](garden/beans/x.md) [c](garden/peas.md)\n",
                                       at: "readme.md", items)
        #expect(outside == "[a](garden/Beans.md) [b](garden/Beans/x.md) [c](garden/peas.md)\n")
        #expect(count == 2)
        let (own, _) = rewrite("[x](beans/x.md) [up](../readme.md)\n", at: "garden/beans.md", items)
        #expect(own == "[x](Beans/x.md) [up](../readme.md)\n")
        let (inside, _) = rewrite("[back](../beans.md) [y](y.md)\n", at: "garden/beans/x.md", items)
        #expect(inside == "[back](../Beans.md) [y](y.md)\n")
    }

    @Test func linksFromADeeperNoteClimb() {
        let (text, _) = rewrite("[a](../garden/beans.md)\n", at: "journal/day.md", [("garden/beans.md", "beans.md")])
        #expect(text == "[a](../beans.md)\n")
        let (into, _) = rewrite("[a](../beans.md)\n", at: "journal/day.md", [("beans.md", "journal/beans.md")])
        #expect(into == "[a](beans.md)\n")
    }

    @Test func linksIntoAMovedFolderFollowIt() {
        let note = "[a](garden/beans.md) [b](garden/) [c](<garden/my notes/x.md>)\n"
        let (text, count) = rewrite(note, at: "readme.md", [("garden", "archive/garden")])
        #expect(text == "[a](archive/garden/beans.md) [b](archive/garden/) [c](<archive/garden/my notes/x.md>)\n")
        #expect(count == 3)
    }

    @Test func aMovedNoteKeepsItsOutgoingLinks() {
        let note = "[up](../readme.md) [side](peas.md) [root](/readme.md) [web](https://example.com/a.md) [self](#top)\n"
        let (text, count) = rewrite(note, at: "garden/beans.md", [("garden/beans.md", "archive/2020/beans.md")])
        #expect(text == "[up](../../readme.md) [side](../../garden/peas.md) [root](/readme.md) [web](https://example.com/a.md) [self](#top)\n")
        #expect(count == 2)
    }

    @Test func linksBetweenItemsMovingTogetherStay() {
        let note = "[a](peas.md) [b](sub/c.md) [img](beans/photo.png) [out](../readme.md)\n"
        let (text, count) = rewrite(note, at: "garden/beans.md", [("garden", "archive/garden")])
        #expect(text == "[a](peas.md) [b](sub/c.md) [img](beans/photo.png) [out](../../readme.md)\n")
        #expect(count == 1)
        let (pair, pairCount) = rewrite(
            "![p](beans/photo.png)\n", at: "garden/beans.md",
            [("garden/beans.md", "archive/beans.md"), ("garden/beans", "archive/beans")])
        #expect(pair == "![p](beans/photo.png)\n")
        #expect(pairCount == 0)
    }

    @Test func spellingOfKeptNamesStaysAndNewNamesFollowTheStyle() {
        let note = "[a](my%20folder/caf%C3%A9.md) [b](<my folder/café.md>)\n"
        let (text, _) = rewrite(note, at: "readme.md", [("my folder/café.md", "año viejo/café.md")])
        #expect(text == "[a](a%C3%B1o%20viejo/caf%C3%A9.md) [b](<año viejo/café.md>)\n")
    }

    @Test func directoryLinksToAMovedReadmeFollowTheNote() {
        let note = "[a](garden/) [b](garden) [c](/garden/)\n"
        let (text, count) = rewrite(note, at: "readme.md", [("garden/readme.md", "archive/readme.md")], readmeOf: "garden")
        #expect(text == "[a](archive/readme.md) [b](archive/readme.md) [c](/archive/readme.md)\n")
        #expect(count == 3)
    }

    @Test func aLinkToTheNotesOwnFolderStillReachesIt() {
        let (text, _) = rewrite("[here](./) [same](.)\n", at: "garden/beans.md", [("garden/beans.md", "beans.md")])
        #expect(text == "[here](./garden/) [same](garden)\n")
    }

    @Test func codeWikiLinksAndHTMLStay() {
        let note = "`[a](garden/beans.md)` [[garden/beans]] <a href=\"garden/beans.md\">x</a>\n\n    [b](garden/beans.md)\n"
        let (text, count) = rewrite(note, at: "readme.md", [("garden/beans.md", "beans.md")])
        #expect(text == note)
        #expect(count == 0)
    }

    @Test func referenceDefinitionsFollow() {
        let note = "See [beans][b].\n\n[b]: garden/beans.md \"Beans\"\n"
        let (text, count) = rewrite(note, at: "readme.md", [("garden/beans.md", "archive/beans.md")])
        #expect(text == "See [beans][b].\n\n[b]: archive/beans.md \"Beans\"\n")
        #expect(count == 1)
    }

    @Test func linksThatClimbAboveTheRootStay() {
        let (text, count) = rewrite("[a](../../x.md)\n", at: "garden/beans.md", [("garden/beans.md", "beans.md")])
        #expect(text == "[a](../../x.md)\n")
        #expect(count == 0)
    }

    @Test func movedPathsAndSources() throws {
        let move = LinkRewriter.Move([.init(path: "garden", newPath: "archive/garden")])
        #expect(move.moved("garden/beans.md") == "archive/garden/beans.md")
        #expect(move.moved("gardens.md") == "gardens.md")
        let inside = move.contains("garden/a/b.md")
        #expect(inside)
        #expect(move.reversed.moved("archive/garden/x.md") == "garden/x.md")
    }
}
