import AnclaCore
import Foundation
import Testing
@testable import AnclaEditor

@Suite struct TableContentTests {
    func content(_ markdown: String, broken: Set<Int> = []) -> (TableContent, NSString) {
        let source = SourceText(markdown)
        let tree = MarkdownParser().parse(source)
        let document = MarkdownDocument(text: source, tree: tree)
        let plan = StylePlanner().plan(document, tree: tree)
        let text = markdown as NSString
        return (TableContent(plan.tables[0], plan: plan, text: text, isBroken: { broken.contains($0) }), text)
    }

    func texts(_ content: TableContent) -> [[String]] {
        content.rows.map { $0.map(\.text) }
    }

    @Test func cellsShowTheirTextWithoutBlanksAround() {
        let (table, _) = content("| a | b |\n|---|:-:|\n|  one  | two words |\n")
        #expect(texts(table) == [["a", "b"], ["one", "two words"]])
        #expect(table.alignments == [.left, .center])
    }

    @Test func alignmentsFollowTheDelimiterRow() {
        let (table, _) = content("| a | b | c |\n|:--|:-:|--:|\n| 1 | 2 | 3 |\n")
        #expect(table.alignments == [.left, .center, .right])
    }

    @Test func escapedPipesShowAsPipes() {
        let (table, _) = content("| a | b |\n|---|---|\n| x \\| y | z |\n")
        #expect(texts(table) == [["a", "b"], ["x | y", "z"]])
    }

    @Test func shortRowsGetEmptyCellsAndLongRowsLoseTheExtraOnes() {
        let (table, _) = content("| a | b |\n|---|---|\n| 1 |\n| 2 | 3 | 4 |\n")
        #expect(texts(table) == [["a", "b"], ["1", ""], ["2", "3"]])
    }

    @Test func hiddenLinkMarkupLeavesTheLinkText() {
        let (table, _) = content("| a |\n|---|\n| see [the guide](guide.md) now |\n", broken: [])
        let cell = table.rows[1][0]
        #expect(cell.text == "see the guide now")
        let links = cell.spans.filter { $0.style == .link(broken: false) }.map(\.range)
        #expect(links == [UTF16Range(location: 4, length: 9)])
    }

    @Test func brokenLinksAreMarked() {
        let (table, _) = content("| a |\n|---|\n| [gone](gone.md) |\n", broken: [0])
        let styles = table.rows[1][0].spans.map(\.style)
        #expect(styles == [.link(broken: true)])
    }

    @Test func emphasisStrongStrikethroughAndCodeAreSpans() {
        let (table, _) = content("| a |\n|---|\n| *it* **bold** ~~old~~ `x` |\n")
        let cell = table.rows[1][0]
        // The delimiters hide; their styles stay on the text they marked up.
        #expect(cell.text == "it bold old x")
        let text = cell.text as NSString
        func spans(_ style: TableCell.Style) -> [String] {
            cell.spans.filter { $0.style == style }.map { text.substring(with: $0.range.nsRange) }
        }
        #expect(spans(.emphasis) == ["it"])
        #expect(spans(.strong) == ["bold"])
        #expect(spans(.strikethrough) == ["old"])
        #expect(spans(.code) == ["x"])
        #expect(spans(.muted).isEmpty)
    }

    @Test func underscoreEmphasisAndEscapesHideTheirMarkup() {
        let (table, _) = content("| a |\n|---|\n| _soft_ \\* star |\n")
        let cell = table.rows[1][0]
        #expect(cell.text == "soft * star")
        let text = cell.text as NSString
        let emphasis = cell.spans.filter { $0.style == .emphasis }.map { text.substring(with: $0.range.nsRange) }
        #expect(emphasis == ["soft"])
    }

    @Test func styledTextInsideALinkKeepsBothStyles() {
        let (table, _) = content("| a |\n|---|\n| [**big** `run`](notes.md) |\n")
        let cell = table.rows[1][0]
        #expect(cell.text == "big run")
        let text = cell.text as NSString
        func spans(_ style: TableCell.Style) -> [String] {
            cell.spans.filter { $0.style == style }.map { text.substring(with: $0.range.nsRange) }
        }
        #expect(spans(.link(broken: false)) == ["big run"])
        #expect(spans(.strong) == ["big"])
        #expect(spans(.code) == ["run"])
    }

    @Test func charactersAfterHiddenMarkupKeepTheirPlaceInTheSource() {
        let markdown = "| a |\n|---|\n| **ab** `c` [d](e.md) |\n"
        let (table, text) = content(markdown)
        let cell = table.rows[1][0]
        #expect(cell.text == "ab c d")
        let rowLine = text.range(of: "| **ab**").location
        let offsets = cell.sourceOffsets.map { $0 + rowLine }
        let characters = offsets.dropLast().map { text.substring(with: NSRange(location: $0, length: 1)) }
        #expect(characters == ["a", "b", " ", "c", " ", "d"])
        let b = text.range(of: "b**").location
        let c = text.range(of: "c`").location
        let d = text.range(of: "d]").location
        #expect(offsets[1] == b)
        #expect(offsets[3] == c)
        #expect(offsets[5] == d)
    }

    @Test func delimitersThatMarkNothingUpStay() {
        let (table, _) = content("| a | b |\n|---|---|\n| ** | x |\n")
        let first = table.rows[1][0].text
        #expect(first == "**")
    }

    @Test func eachCharacterKnowsItsPlaceInTheRowLine() {
        let markdown = "| a |\n|---|\n|  [ab](x.md) \\| c |\n"
        let (table, text) = content(markdown)
        let cell = table.rows[1][0]
        #expect(cell.text == "ab | c")
        let rowLine = text.range(of: "|  [ab]").location
        let offsets = cell.sourceOffsets.map { $0 + rowLine }
        let characters = offsets.dropLast().map { text.substring(with: NSRange(location: $0, length: 1)) }
        #expect(characters == ["a", "b", " ", "|", " ", "c"])
        // The end maps past the last character shown.
        let end = offsets.last ?? 0
        let expectedEnd = text.range(of: " c |").location + 2
        #expect(end == expectedEnd)
    }

    @Test func rowsInsideAQuoteCountFromTheirLineStart() {
        let markdown = "> | a | b |\n> |---|---|\n> | 1 | 2 |\n"
        let (table, text) = content(markdown)
        #expect(texts(table) == [["a", "b"], ["1", "2"]])
        let secondRow = text.range(of: "> | 1").location
        let one = table.rows[1][0].sourceOffsets[0] + secondRow
        #expect(text.substring(with: NSRange(location: one, length: 1)) == "1")
    }

    @Test func rowsKnowTheirLines() {
        let markdown = "intro\n\n| a |\n|---|\n| 1 |\n| 2 |\n"
        let (table, text) = content(markdown)
        let lines = table.rowLines.map { text.substring(with: NSRange(location: $0, length: 1)) }
        #expect(lines == ["|", "|", "|"])
        let header = text.range(of: "| a |").location
        let first = table.rowLines.first ?? -1
        #expect(first == header)
    }

    @Test func contentWithTheSameCellsCompareEqualWhereverTheTableSits() {
        let (first, _) = content("| a |\n|---|\n| 1 |\n")
        let (second, _) = content("text before\n\n| a |\n|---|\n| 1 |\n")
        #expect(first.layoutKey == second.layoutKey)
    }

    @Test func notesWithCarriageReturnsKeepThemOutOfCells() {
        let markdown = "| a | b |\r\n|---|---|\r\n| 1 | 2 |\r\n"
        let (table, text) = content(markdown)
        #expect(texts(table) == [["a", "b"], ["1", "2"]])
        let second = text.range(of: "| 1").location
        let lines = table.rowLines
        #expect(lines == [0, second])
        let end = (table.rows[1][1].sourceOffsets.last ?? 0) + second
        #expect(text.substring(with: NSRange(location: end, length: 1)) == " ")
    }

    @Test func aHeaderAloneIsATableOfOneRow() {
        let (table, _) = content("| a | b |\n|--:|---|\n")
        #expect(texts(table) == [["a", "b"]])
        #expect(table.alignments == [.right, .left])
    }

    @Test func emptyCellsMapBetweenTheirPipes() {
        let markdown = "| a | b |\n|---|---|\n| 1 |   |\n| 2 |\n"
        let (table, text) = content(markdown)
        let empty = table.rows[1][1]
        #expect(empty.text == "")
        let emptyCount = empty.sourceOffsets.count
        #expect(emptyCount == 1)
        let row = text.range(of: "| 1 |").location
        let place = (empty.sourceOffsets.first ?? 0) + row
        // Between the second and third pipes of "| 1 |   |".
        #expect(place >= row + 5)
        #expect(place <= row + 8)
        let missing = table.rows[2][1]
        let rowEnd = text.range(of: "| 2 |").location + 5
        let missingPlace = (missing.sourceOffsets.first ?? 0) + text.range(of: "| 2 |").location
        #expect(missingPlace == rowEnd)
    }

    @Test func escapedPipesInCodeSpansShowAsPipes() {
        let (table, _) = content("| a |\n|---|\n| `x \\| y` |\n")
        let cell = table.rows[1][0]
        #expect(cell.text == "x | y")
        let text = cell.text as NSString
        let code = cell.spans.filter { $0.style == .code }.map { text.substring(with: $0.range.nsRange) }
        #expect(code == ["x | y"])
    }

    @Test func offsetsThatFollowEachOtherAreReadBackAsGiven() {
        let given = [3, 4, 5, 9, 10, 14, 20, 21, 22]
        let offsets = SourceOffsets(given)
        #expect(Array(offsets) == given)
        #expect(offsets.count == 9)
        #expect(offsets[5] == 14)
        #expect(offsets.firstIndex(of: 10) == 4)
    }

    @Test func offsetsWithNoJumpsAndNoOffsetsAreReadBack() {
        let straight = SourceOffsets([7, 8, 9, 10])
        #expect(Array(straight) == [7, 8, 9, 10])
        let one = SourceOffsets([2])
        #expect(Array(one) == [2])
        let none = SourceOffsets([])
        #expect(none.isEmpty)
    }

    @Test func equalOffsetsAreEqualCells() {
        let first = SourceOffsets([1, 2, 5])
        let second = SourceOffsets([1, 2, 5])
        let other = SourceOffsets([1, 2, 6])
        #expect(first == second)
        #expect(first != other)
    }

    @Test func aCellWithHiddenMarkupJumpsOverIt() {
        let markdown = "| a |\n|---|\n| x **ab** y |\n"
        let (table, _) = content(markdown)
        let offsets = Array(table.rows[1][0].sourceOffsets)
        // "x ab y" and its end: the two asterisks on each side of "ab" are skipped.
        #expect(offsets == [2, 3, 6, 7, 10, 11, 12])
    }
}
