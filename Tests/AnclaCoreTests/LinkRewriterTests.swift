import AnclaCore
import Foundation
import Testing

@Suite struct LinkRewriterTests {
    /// The text of `note` at `notePath` after renaming the item at `path` to `name` in its folder, and the number of
    /// destinations changed.
    private func rewrite(
        _ note: String, at notePath: String = "notes/source.md", _ path: String, to name: String,
        readmeOf: String? = nil
    ) -> (String, Int) {
        let item = LinkRewriter.Move.Item(path: path, newPath: renamed(path, to: name), readmeOf: readmeOf)
        guard let result = LinkRewriter.rewrite(Data(note.utf8), notePath: notePath, move: LinkRewriter.Move([item]))
        else { return ("<not UTF-8>", -1) }
        return (String(decoding: result.bytes, as: UTF8.self), result.changes)
    }

    private func renamed(_ path: String, to name: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return name }
        return String(path[...slash]) + name
    }

    @Test func bareAndDotSlashLinksKeepTheirStyle() {
        let (text, count) = rewrite("See [a](target.md) and [b](./target.md).\n", "notes/target.md", to: "renamed.md")
        #expect(text == "See [a](renamed.md) and [b](./renamed.md).\n")
        #expect(count == 2)
    }

    @Test func parentAndRootedLinks() {
        let note = "[up](../notes/target.md) [root](/notes/target.md) [other](../elsewhere/target.md)\n"
        let (text, count) = rewrite(note, at: "journal/day.md", "notes/target.md", to: "new.md")
        #expect(text == "[up](../notes/new.md) [root](/notes/new.md) [other](../elsewhere/target.md)\n")
        #expect(count == 2)
    }

    @Test func anchorsAndQueriesStay() {
        let (text, _) = rewrite("[a](target.md#Some-Heading) [b](target.md?x=1#y)\n", "notes/target.md", to: "t2.md")
        #expect(text == "[a](t2.md#Some-Heading) [b](t2.md?x=1#y)\n")
    }

    @Test func percentEncodingOfOtherComponentsStays() {
        let note = "[a](../my%20folder/target.md) [b](<../my folder/target.md>)\n"
        let (text, count) = rewrite(note, at: "notes/source.md", "my folder/target.md", to: "new name.md")
        #expect(text == "[a](../my%20folder/new%20name.md) [b](<../my folder/new name.md>)\n")
        #expect(count == 2)
    }

    @Test func nonASCIIFollowsTheLinkStyle() {
        let encoded = "[a](caf%C3%A9.md) [b](café.md)\n"
        let (text, _) = rewrite(encoded, "notes/café.md", to: "té.md")
        #expect(text == "[a](t%C3%A9.md) [b](té.md)\n")
    }

    @Test func specialCharactersInTheNewNameAreEncoded() {
        let (text, _) = rewrite("[a](target.md)\n", "notes/target.md", to: "50% (draft) #1?.md")
        #expect(text == "[a](50%25%20%28draft%29%20%231%3F.md)\n")
    }

    @Test func referenceDefinitionsChangeAndUsesDoNot() {
        let note = "Read [the guide][g] and [g].\n\n[g]: ./target.md \"Title\"\n[h]: other.md\n"
        let (text, count) = rewrite(note, "notes/target.md", to: "guide.md")
        #expect(text == "Read [the guide][g] and [g].\n\n[g]: ./guide.md \"Title\"\n[h]: other.md\n")
        #expect(count == 1)
    }

    @Test func imagesChange() {
        let (text, _) = rewrite("![chart](img/chart.png)\n", "notes/img", to: "images")
        #expect(text == "![chart](images/chart.png)\n")
    }

    @Test func codeSpansAndBlocksNeverChange() {
        let note = "`[a](target.md)`\n\n```\n[b](target.md)\n```\n\n    [c](target.md)\n\n[d](target.md)\n"
        let (text, count) = rewrite(note, "notes/target.md", to: "new.md")
        #expect(text == "`[a](target.md)`\n\n```\n[b](target.md)\n```\n\n    [c](target.md)\n\n[d](new.md)\n")
        #expect(count == 1)
    }

    @Test func wikiLinksAndHTMLStayAsWritten() {
        let note = "[[target]] [[target.md|alias]] <a href=\"target.md\">x</a> <img src=\"target.md\">\n"
        let (text, count) = rewrite(note, "notes/target.md", to: "new.md")
        #expect(text == note)
        #expect(count == 0)
    }

    @Test func folderRenameRewritesLinksIntoIt() {
        let note = "[a](guides/setup.md) [b](guides/) [c](guides) [d](./guides/deep/x.md#h) [e](guidesx/y.md)\n"
        let (text, count) = rewrite(note, at: "readme.md", "guides", to: "manuals")
        #expect(text == "[a](manuals/setup.md) [b](manuals/) [c](manuals) [d](./manuals/deep/x.md#h) [e](guidesx/y.md)\n")
        #expect(count == 4)
    }

    @Test func linksFromInsideARenamedFolderThatDoNotNameItStay() {
        let note = "[a](sibling.md) [b](../guides/sibling.md) [c](/guides/sibling.md) [d](../readme.md)\n"
        let (text, count) = rewrite(note, at: "guides/setup.md", "guides", to: "manuals")
        #expect(text == "[a](sibling.md) [b](../manuals/sibling.md) [c](/manuals/sibling.md) [d](../readme.md)\n")
        #expect(count == 2)
    }

    @Test func folderLinksOpeningARenamedReadmeGetTheNewName() {
        let note = "[a](guides/) [b](guides) [c](guides/readme.md) [d](guides/#top)\n"
        let (text, count) = rewrite(note, at: "readme.md", "guides/readme.md", to: "intro.md", readmeOf: "guides")
        #expect(text == "[a](guides/intro.md) [b](guides/intro.md) [c](guides/intro.md) [d](guides/intro.md#top)\n")
        #expect(count == 4)
    }

    @Test func pathsThatClimbAndComeBackKeepTheirShape() {
        let note = "[a](../notes/target.md) [b](./../notes/./target.md) [c](sub/../target.md) [d](notes//x.md)\n"
        let (text, count) = rewrite(note, "notes/target.md", to: "new.md")
        #expect(text == "[a](../notes/new.md) [b](./../notes/./new.md) [c](sub/../new.md) [d](notes//x.md)\n")
        #expect(count == 3)
    }

    @Test func linksFromInsideARenamedFolderNamingItFollow() {
        let note = "[a](../guides/deep/x.md) [b](../guides/../guides/y.md) [c](./../guides)\n"
        let (text, count) = rewrite(note, at: "guides/deep/setup.md", "guides", to: "manuals")
        #expect(text == note)
        #expect(count == 0)
        let (inner, innerCount) = rewrite(note, at: "guides/setup.md", "guides", to: "manuals")
        #expect(inner == "[a](../manuals/deep/x.md) [b](../guides/../manuals/y.md) [c](./../manuals)\n")
        #expect(innerCount == 3)
    }

    @Test func aRenamedNoteRewritesItsOwnLinksToItself() {
        let note = "[top](target.md#top) [here](./target.md) [anchor](#top)\n"
        let (text, count) = rewrite(note, at: "notes/target.md", "notes/target.md", to: "new.md")
        #expect(text == "[top](new.md#top) [here](./new.md) [anchor](#top)\n")
        #expect(count == 2)
    }

    @Test func rootFolderLinksOpeningARenamedReadme() {
        let note = "[a](/) [b](./) [c](../)\n"
        let (text, count) = rewrite(note, at: "notes/source.md", "readme.md", to: "home.md", readmeOf: "")
        #expect(text == "[a](/home.md) [b](./) [c](../home.md)\n")
        #expect(count == 2)
    }

    @Test func aNewLetterCaseIsWritten() {
        let note = "[a](target.md) [b](../notes/TARGET.md#x) [c](targets.md)\n"
        let (text, count) = rewrite(note, "notes/target.md", to: "Target.md")
        #expect(text == "[a](Target.md) [b](../notes/Target.md#x) [c](targets.md)\n")
        #expect(count == 2)
    }

    @Test func letterCaseMismatchesAreFollowed() {
        let (text, _) = rewrite("[a](Target.md)\n", "notes/target.md", to: "new.md")
        #expect(text == "[a](new.md)\n")
    }

    @Test func externalLinksAndSelfAnchorsStay() {
        let note = "[a](https://example.com/target.md) [b](#target) [c](mailto:x@example.com)\n"
        let (text, count) = rewrite(note, "notes/target.md", to: "new.md")
        #expect(text == note)
        #expect(count == 0)
    }

    @Test func everyOtherByteIsKept() {
        let note = "---\ntitle: x\n---\r\n# Head\r\n\r\n* [a]( target.md  \"t\" )\ttrailing  \r\nno newline at end"
        let (text, count) = rewrite(note, "notes/target.md", to: "new.md")
        let expected = "---\ntitle: x\n---\r\n# Head\r\n\r\n* [a]( new.md  \"t\" )\ttrailing  \r\nno newline at end"
        #expect(text == expected)
        #expect(count == 1)
    }

    @Test func byteOrderMarkIsKept() {
        let note = "\u{FEFF}[a](target.md)\n"
        let (text, _) = rewrite(note, "notes/target.md", to: "new.md")
        #expect(text == "\u{FEFF}[a](new.md)\n")
    }

    @Test func notUTF8IsRefused() {
        let move = LinkRewriter.Move([.init(path: "notes/target.md", newPath: "notes/new.md")])
        let result = LinkRewriter.rewrite(Data([0x5B, 0xFF, 0x5D]), notePath: "notes/source.md", move: move)
        #expect(result == nil)
    }

    @Test func movedPaths() {
        let rename = LinkRewriter.Move([.init(path: "a/b", newPath: "a/c")])
        #expect(rename.isRename)
        #expect(rename.moved("a/b/x.md") == "a/c/x.md")
        #expect(rename.moved("a/bx.md") == "a/bx.md")
        #expect(rename.moved("a/b") == "a/c")
        let move = LinkRewriter.Move([.init(path: "a/b", newPath: "c/b")])
        #expect(!move.isRename)
    }

    @Test func sourcesAndLinkingNotes() throws {
        let snapshot = RepositorySnapshot(
            files: ["readme.md", "guides/setup.md", "guides/tips.md", "other.md"], directories: [])
        let texts = [
            "readme.md": "[s](guides/setup.md) [[tips]]\n",
            "guides/setup.md": "[t](tips.md)\n",
            "guides/tips.md": "plain\n",
            "other.md": "<a href=\"guides/tips.md\">x</a>\n",
        ]
        let index = RepositoryIndex.build(snapshot: snapshot) { Data((texts[$0] ?? "").utf8) }
        let sources = LinkRewriter.sources(in: index, linkingTo: "guides/tips.md")
        #expect(sources == ["guides/setup.md"])
        let folder = LinkRewriter.sources(in: index, linkingTo: "guides")
        #expect(folder == ["guides/setup.md", "readme.md"])
        let linking = index.notesLinking(into: "guides")
        #expect(linking == ["other.md", "readme.md"])
    }

    @Test func linkFormat() {
        #expect(LinkFormat.destination(from: "a/b/note.md", to: "a/c/target.md") == "../c/target.md")
        #expect(LinkFormat.destination(from: "a/note.md", to: "a/target.md") == "target.md")
        #expect(LinkFormat.destination(from: "note.md", to: "my notes/a b.md") == "my%20notes/a%20b.md")
        #expect(LinkFormat.destination(from: nil, to: "a/x.md") == "a/x.md")
        #expect(LinkFormat.destination(from: "a/x.md", to: "a/x.md") == "x.md")
        #expect(LinkFormat.destination(from: "a/b/x.md", to: "top.md") == "../../top.md")
        let link = LinkFormat.link(title: "Plan [draft]", from: "a/x.md", to: "a/plan.md")
        #expect(link == "[Plan \\[draft\\]](plan.md)")
    }
}
