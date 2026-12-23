import AnclaEditor
import Foundation
import Testing

/// Texts are written with the selection marked: `⟨` and `⟩` around a selection, `‸` for a caret.
private enum Marked {
    static func parse(_ marked: String) -> (NSString, UTF16Range) {
        var text = ""
        var start = 0
        var end = 0
        var offset = 0
        for character in marked {
            switch character {
            case "‸":
                start = offset
                end = offset
            case "⟨": start = offset
            case "⟩": end = offset
            default:
                text.append(character)
                offset += String(character).utf16.count
            }
        }
        return (text as NSString, UTF16Range(location: start, length: end - start))
    }

    static func render(_ text: String, _ selection: UTF16Range) -> String {
        let string = text as NSString
        let before = string.substring(to: selection.location)
        let inside = string.substring(with: selection.nsRange)
        let after = string.substring(from: selection.end)
        return selection.length == 0 ? before + "‸" + after : before + "⟨" + inside + "⟩" + after
    }

    static func run(_ marked: String, _ command: (NSString, UTF16Range) -> FormatChange?) -> String? {
        let (text, selection) = parse(marked)
        guard let change = command(text, selection) else { return nil }
        return render(change.applied(to: text), change.selection)
    }
}

private func bold(_ marked: String) -> String? {
    Marked.run(marked) { MarkdownFormat.toggle(.bold, in: $0, selection: $1) }
}

private func italic(_ marked: String) -> String? {
    Marked.run(marked) { MarkdownFormat.toggle(.italic, in: $0, selection: $1) }
}

@Suite struct InlineFormatTests {
    @Test func wrapsTheSelection() {
        let result = bold("a ⟨word⟩ b")
        #expect(result == "a **⟨word⟩** b")
    }

    @Test func unwrapsWhenTheMarkersAreOutside() {
        let result = bold("a **⟨word⟩** b")
        #expect(result == "a ⟨word⟩ b")
    }

    @Test func unwrapsWhenTheMarkersAreSelected() {
        let result = bold("a ⟨**word**⟩ b")
        #expect(result == "a ⟨word⟩ b")
    }

    @Test func unwrapsUnderscores() {
        let strong = bold("a __wo‸rd__ b")
        let emphasis = italic("a _wo‸rd_ b")
        #expect(strong == "a wo‸rd b")
        #expect(emphasis == "a wo‸rd b")
    }

    @Test func caretActsOnItsWord() {
        let result = bold("one tw‸o three")
        #expect(result == "one **tw‸o** three")
    }

    @Test func caretAtTheEndOfAWordStaysInside() {
        let result = bold("one two‸ three")
        #expect(result == "one **two‸** three")
    }

    @Test func caretInsideASpanUnwrapsIt() {
        let result = bold("a **big wo‸rd** b")
        #expect(result == "a big wo‸rd b")
    }

    @Test func caretWithNoWordInsertsAPair() {
        let result = bold("a ‸ b")
        #expect(result == "a **‸** b")
    }

    @Test func emptyPairIsTakenOut() {
        let result = bold("a **‸** b")
        #expect(result == "a ‸ b")
    }

    @Test func italicOnBoldAddsEmphasis() {
        let added = italic("**wo‸rd**")
        let removed = italic("***wo‸rd***")
        #expect(added == "***wo‸rd***")
        #expect(removed == "**wo‸rd**")
    }

    @Test func boldOnBoldItalicKeepsEmphasis() {
        let result = bold("***wo‸rd***")
        #expect(result == "*wo‸rd*")
    }

    @Test func selectionSpanningSpansJoinsThem() {
        let result = bold("⟨a **b** c⟩")
        #expect(result == "**⟨a b c⟩**")
    }

    @Test func selectionOverlappingASpanExtendsIt() {
        let result = bold("**a ⟨b** c⟩ d")
        #expect(result == "**a ⟨b c⟩** d")
    }

    @Test func spacesAroundTheSelectionStayOutside() {
        let result = bold("a⟨ word ⟩b")
        #expect(result == "a **⟨word⟩** b")
    }

    @Test func aListBulletIsNotEmphasis() {
        let result = italic("* it‸em")
        #expect(result == "* *it‸em*")
    }

    @Test func markersInCodeAreNotEmphasis() {
        let result = bold("`**` wo‸rd `**`")
        #expect(result == "`**` **wo‸rd** `**`")
    }

    @Test func strikethroughAndCode() {
        let struck = Marked.run("a ⟨word⟩") { MarkdownFormat.toggle(.strikethrough, in: $0, selection: $1) }
        let unstruck = Marked.run("a ~~wo‸rd~~") { MarkdownFormat.toggle(.strikethrough, in: $0, selection: $1) }
        let code = Marked.run("a ⟨word⟩") { MarkdownFormat.toggle(.code, in: $0, selection: $1) }
        let uncode = Marked.run("a `wo‸rd`") { MarkdownFormat.toggle(.code, in: $0, selection: $1) }
        #expect(struck == "a ~~⟨word⟩~~")
        #expect(unstruck == "a wo‸rd")
        #expect(code == "a `⟨word⟩`")
        #expect(uncode == "a wo‸rd")
    }

    @Test func codeAroundBackticksUsesALongerFence() {
        let result = Marked.run("⟨a ` b⟩") { MarkdownFormat.toggle(.code, in: $0, selection: $1) }
        #expect(result == "``⟨a ` b⟩``")
    }

    @Test func selectionAcrossLinesIsRefused() {
        let lf = bold("⟨one\ntwo⟩")
        #expect(lf == nil)
    }

    @Test func selectionWithItsLineBreakWrapsTheLine() {
        let result = bold("⟨one\r\n⟩two")
        #expect(result == "**⟨one⟩**\r\ntwo")
    }

    @Test func onlyTheMarkersChange() {
        let (text, selection) = Marked.parse("x\r\na ⟨wörd⟩ b\r\n")
        let change = MarkdownFormat.toggle(.bold, in: text, selection: selection)
        let inserted = change?.replacements.map(\.text) ?? []
        let lengths = change?.replacements.map(\.range.length) ?? []
        #expect(inserted == ["**", "**"])
        #expect(lengths == [0, 0])
    }
}

@Suite struct LinkFormatTests {
    @Test func selectionBecomesLinkText() {
        let result = Marked.run("see ⟨the page⟩ now") { MarkdownFormat.toggleLink(in: $0, selection: $1) }
        #expect(result == "see [the page](‸) now")
    }

    @Test func caretInsertsAnEmptyLink() {
        let result = Marked.run("see ‸ now") { MarkdownFormat.toggleLink(in: $0, selection: $1) }
        #expect(result == "see [‸]() now")
    }

    @Test func linkIsTakenOff() {
        let selected = Marked.run("see ⟨[the page](a/b.md)⟩ now") { MarkdownFormat.toggleLink(in: $0, selection: $1) }
        let caret = Marked.run("see [the p‸age](a/(b).md) now") { MarkdownFormat.toggleLink(in: $0, selection: $1) }
        #expect(selected == "see ⟨the page⟩ now")
        #expect(caret == "see ⟨the page⟩ now")
    }

    @Test func imageIsNotALink() {
        let result = Marked.run("![a‸](b.png)") { MarkdownFormat.toggleLink(in: $0, selection: $1) }
        #expect(result == "![a[‸]()](b.png)")
    }
}

@Suite struct LineFormatTests {
    private func list(_ kind: ListKind, _ marked: String) -> String? {
        Marked.run(marked) { MarkdownFormat.toggleList(kind, in: $0, selection: $1) }
    }

    @Test func bulletsEveryFilledLine() {
        let result = list(.bulleted, "⟨one\n\ntwo⟩\nthree")
        #expect(result == "⟨- one\n\n- two⟩\nthree")
    }

    @Test func bulletsTheCaretLine() {
        let result = list(.bulleted, "one\ntw‸o\n")
        #expect(result == "one\n- tw‸o\n")
    }

    @Test func removesBulletsWhenAllHaveThem() {
        let result = list(.bulleted, "⟨- one\n* two⟩")
        #expect(result == "⟨one\ntwo⟩")
    }

    @Test func numbersSequentially() {
        let result = list(.numbered, "⟨one\n- two\n3. three⟩")
        #expect(result == "⟨1. one\n2. two\n3. three⟩")
    }

    @Test func numberedBecomesBulleted() {
        let result = list(.bulleted, "1.  on‸e")
        #expect(result == "-  on‸e")
    }

    @Test func removingAListMarkerTakesTheTaskBox() {
        let result = list(.bulleted, "- [ ] on‸e")
        #expect(result == "on‸e")
    }

    @Test func listKeepsIndentationAndQuote() {
        let result = list(.bulleted, ">   on‸e")
        #expect(result == ">   - on‸e")
    }

    @Test func blankLineGetsAMarker() {
        let result = list(.bulleted, "a\n‸\nb")
        #expect(result == "a\n- ‸\nb")
    }

    @Test func quotesAndUnquotes() {
        let quoted = Marked.run("⟨one\n\ntwo⟩") { MarkdownFormat.toggleQuote(in: $0, selection: $1) }
        let unquoted = Marked.run("⟨> one\n>\n>two⟩") { MarkdownFormat.toggleQuote(in: $0, selection: $1) }
        #expect(quoted == "⟨> one\n>\n> two⟩")
        #expect(unquoted == "⟨one\n\ntwo⟩")
    }

    @Test func taskToggles() {
        let check = Marked.run("- [ ] bu‸y") { MarkdownFormat.toggleTask(in: $0, selection: $1) }
        let uncheck = Marked.run("- [X] bu‸y") { MarkdownFormat.toggleTask(in: $0, selection: $1) }
        let item = Marked.run("1. bu‸y") { MarkdownFormat.toggleTask(in: $0, selection: $1) }
        let plain = Marked.run("  bu‸y") { MarkdownFormat.toggleTask(in: $0, selection: $1) }
        let bare = Marked.run("-‸") { MarkdownFormat.toggleTask(in: $0, selection: $1) }
        #expect(check == "- [x] bu‸y")
        #expect(uncheck == "- [ ] bu‸y")
        #expect(item == "1. [ ] bu‸y")
        #expect(plain == "  - [ ] bu‸y")
        #expect(bare == "- [ ] ‸")
    }

    @Test func mixedTasksAreCheckedTogether() {
        let result = Marked.run("⟨- [x] a\n- [ ] b⟩") { MarkdownFormat.toggleTask(in: $0, selection: $1) }
        #expect(result == "⟨- [x] a\n- [x] b⟩")
    }

    @Test func headingsAreSetReplacedAndRemoved() {
        let set = Marked.run("Ti‸tle") { MarkdownFormat.setHeading(2, in: $0, selection: $1) }
        let replaced = Marked.run("#  Ti‸tle") { MarkdownFormat.setHeading(3, in: $0, selection: $1) }
        let removed = Marked.run("### Ti‸tle") { MarkdownFormat.setHeading(0, in: $0, selection: $1) }
        let notAHeading = Marked.run("#hash‸tag") { MarkdownFormat.setHeading(0, in: $0, selection: $1) }
        #expect(set == "## Ti‸tle")
        #expect(replaced == "###  Ti‸tle")
        #expect(removed == "Ti‸tle")
        #expect(notAHeading == "#hash‸tag")
    }

    @Test func sameHeadingLevelChangesNothing() {
        let (text, selection) = Marked.parse("## Ti‸tle")
        let change = MarkdownFormat.setHeading(2, in: text, selection: selection)
        #expect(change.replacements.isEmpty)
    }
}

@Suite struct CodeBlockFormatTests {
    private func code(_ marked: String, _ ending: LineEnding = .lf) -> String? {
        Marked.run(marked) { MarkdownFormat.toggleCodeBlock(in: $0, selection: $1, lineEnding: ending) }
    }

    @Test func blankLineGetsAnEmptyBlock() {
        let result = code("a\n‸\nb")
        #expect(result == "a\n```\n‸\n```\nb")
    }

    @Test func selectedLinesAreFenced() {
        let result = code("⟨one\ntwo⟩\nthree")
        #expect(result == "```\n⟨one\ntwo⟩\n```\nthree")
    }

    @Test func lastLineWithoutABreakIsFenced() {
        let result = code("a\r\nb‸", .crlf)
        #expect(result == "a\r\n```\r\nb‸\r\n```")
    }

    @Test func fencesAreTakenOff() {
        let result = code("⟨```\none\n```⟩\nafter")
        #expect(result == "⟨one\n⟩after")
    }

    @Test func fencesAtTheEndAreTakenOff() {
        let result = code("x\n⟨```\none\n```⟩")
        #expect(result == "x\n⟨one⟩")
    }

    @Test func blockHoldingAFenceGetsALongerOne() {
        let result = code("⟨a\n```\nb⟩")
        #expect(result == "````\n⟨a\n```\nb⟩\n````")
    }
}

@Suite struct ListIndentTests {
    @Test func indentsByTheSiblingMarker() {
        let result = Marked.run("1. one\n2. tw‸o") { MarkdownFormat.indentListItems(in: $0, selection: $1) }
        #expect(result == "1. one\n   2. tw‸o")
    }

    @Test func indentsByTheItemsOwnMarker() {
        let result = Marked.run("- on‸e") { MarkdownFormat.indentListItems(in: $0, selection: $1) }
        #expect(result == "  - on‸e")
    }

    @Test func indentsWithTabsWhenTheListDoes() {
        let result = Marked.run("- a\n\t- b‸") { MarkdownFormat.indentListItems(in: $0, selection: $1) }
        #expect(result == "- a\n\t\t- b‸")
    }

    @Test func indentsEverySelectedItem() {
        let result = Marked.run("- a\n⟨- b\n- c⟩") { MarkdownFormat.indentListItems(in: $0, selection: $1) }
        #expect(result == "- a\n⟨  - b\n  - c⟩")
    }

    @Test func outdentsToTheParent() {
        let result = Marked.run("- a\n    - b‸") { MarkdownFormat.outdentListItems(in: $0, selection: $1) }
        #expect(result == "- a\n- b‸")
    }

    @Test func plainLinesAreNotIndented() {
        let indent = Marked.run("plain‸") { MarkdownFormat.indentListItems(in: $0, selection: $1) }
        let outdent = Marked.run("plain‸") { MarkdownFormat.outdentListItems(in: $0, selection: $1) }
        #expect(indent == nil)
        #expect(outdent == nil)
    }

    @Test func topLevelItemDoesNotOutdent() {
        let (text, selection) = Marked.parse("- a‸")
        let change = MarkdownFormat.outdentListItems(in: text, selection: selection)
        let empty = change?.replacements.isEmpty ?? false
        #expect(empty)
    }
}

@Suite struct MoveLinesTests {
    private func move(_ up: Bool, _ marked: String) -> String? {
        Marked.run(marked) { MarkdownFormat.moveLines(up: up, in: $0, selection: $1) }
    }

    @Test func movesTheCaretLineUp() {
        let result = move(true, "a\nb‸\nc\n")
        #expect(result == "b‸\na\nc\n")
    }

    @Test func movesSelectedLinesDown() {
        let result = move(false, "⟨a\nb⟩\nc\n")
        #expect(result == "c\n⟨a\nb⟩\n")
    }

    @Test func lastLineWithoutABreakStaysWithoutOne() {
        let result = move(true, "a\r\nb‸")
        #expect(result == "b‸\r\na")
    }

    @Test func lineBreaksStayInPlace() {
        let result = move(false, "a‸\r\nb\nc")
        #expect(result == "b\r\na‸\nc")
    }

    @Test func stopsAtTheEdges() {
        let top = move(true, "a‸\nb")
        let bottom = move(false, "a\nb‸")
        let beforeFinalBreak = move(false, "a\nb‸\n")
        #expect(top == nil)
        #expect(bottom == nil)
        #expect(beforeFinalBreak == nil)
    }
}

@Suite struct FormatChangeTests {
    @Test func combinedKeepsTheTextBetween() {
        let text = "abcdef" as NSString
        let change = FormatChange(
            [TextReplacement(inserting: "[", at: 1), TextReplacement(UTF16Range(location: 3, length: 2), "X")],
            selection: UTF16Range(location: 0, length: 0))
        let combined = change.combined(in: text)
        #expect(combined == TextReplacement(UTF16Range(location: 1, length: 4), "[bcX"))
        #expect(change.applied(to: text) == "a[bcXf")
    }
}
