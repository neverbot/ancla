import AnclaCore
import Foundation
import Testing
@testable import AnclaEditor

/// Measures text one point per character: words split at spaces, lines broken greedily, a word longer than a line
/// broken anywhere.
private struct CharacterMeasure: TableTextLocating {
    let cells: [[String]]
    let lineHeight: Double = 10

    func widths(row: Int, column: Int) -> (minimum: Double, maximum: Double) {
        let text = cells[row][column]
        let longest = text.split(separator: " ").map(\.count).max() ?? 0
        return (Double(longest), Double(text.count))
    }

    func height(row: Int, column: Int, width: Double) -> Double {
        Double(lines(cells[row][column], width: Int(width))) * lineHeight
    }

    /// Places the caret by rounding to the nearest character edge on the line at `point.y`.
    func location(row: Int, column: Int, width: Double, at point: CGPoint) -> (caret: Int, character: Int?) {
        let text = Array(cells[row][column])
        let starts = lineStarts(String(text), width: Int(width))
        let line = min(max(Int(point.y / lineHeight), 0), starts.count - 1)
        let start = starts[line]
        let end = line + 1 < starts.count ? starts[line + 1] : text.count
        var length = end - start
        while length > 0, text[start + length - 1] == " " { length -= 1 }
        let caret = start + min(max(Int(point.x.rounded()), 0), length)
        let under = point.x >= 0 && Int(point.x) < length ? start + Int(point.x) : nil
        return (caret, under)
    }

    /// Where each line starts, breaking as `lines` does.
    private func lineStarts(_ text: String, width: Int) -> [Int] {
        var starts = [0]
        var used = 0
        var index = 0
        for word in text.split(separator: " ", omittingEmptySubsequences: false) {
            let length = word.count
            if used > 0, used + 1 + length > width {
                starts.append(index)
                used = 0
            } else if used > 0 {
                used += 1
            }
            used += length
            index += length + 1
        }
        return starts
    }

    private func lines(_ text: String, width: Int) -> Int {
        guard width > 0 else { return text.count }
        var lines = 1
        var used = 0
        for word in text.split(separator: " ") {
            var length = word.count
            if used > 0 {
                if used + 1 + length <= width {
                    used += 1 + length
                    continue
                }
                lines += 1
                used = 0
            }
            while length > width {
                lines += 1
                length -= width
            }
            used = length
        }
        return lines
    }
}

/// Measures the first row twice as wide, as a bolder face would.
private struct WideHeaderMeasure: TableTextMeasuring {
    let base: CharacterMeasure
    var lineHeight: Double { base.lineHeight }

    func widths(row: Int, column: Int) -> (minimum: Double, maximum: Double) {
        let widths = base.widths(row: row, column: column)
        let scale = row == 0 ? 2.0 : 1.0
        return (widths.minimum * scale, widths.maximum * scale)
    }

    func height(row: Int, column: Int, width: Double) -> Double {
        base.height(row: row, column: column, width: row == 0 ? width / 2 : width)
    }
}

@Suite struct TableGeometryTests {
    let padding = TableGeometry.Padding(horizontal: 2, vertical: 1)

    func geometry(_ cells: [[String]], available: Double) -> TableGeometry {
        TableGeometry(rows: cells.count, columns: cells.first?.count ?? 0, available: available, padding: padding,
                      rule: 1, measuring: CharacterMeasure(cells: cells))
    }

    @Test func everythingFitsAtItsFullWidth() {
        let table = geometry([["ab", "cdef"], ["g", "hi"]], available: 100)
        // Text plus 2 points of padding on each side.
        #expect(table.columnWidths == [6, 8])
        // Two columns and three rules.
        #expect(table.width == 17)
        #expect(table.rowHeights == [12, 12])
    }

    @Test func aWiderHeaderFaceWidensItsColumn() {
        let cells = [["ab", "x"], ["abc", "y"]]
        let plain = geometry(cells, available: 100)
        let bold = TableGeometry(rows: 2, columns: 2, available: 100, padding: padding, rule: 1,
                                 measuring: WideHeaderMeasure(base: CharacterMeasure(cells: cells)))
        // Plain, the body's three characters set the width; bold, the header's two take four points.
        let plainFirst = plain.columnWidths[0]
        let boldFirst = bold.columnWidths[0]
        #expect(plainFirst == 7)
        #expect(boldFirst == 8)
    }

    @Test func aTableThatFitsIsNotStretched() {
        let table = geometry([["a"]], available: 500)
        #expect(table.width == 7)
    }

    @Test func spareRoomGoesToColumnsByHowMuchTheyWantBeyondTheirWords() {
        // Column 0: minimum 4 + 4, maximum 4 + 4. Column 1: minimum 6 + 4, maximum 28 + 4.
        let cells = [["word", "short words in a longer cell"]]
        let table = geometry(cells, available: 31)
        // 31 - 3 rules = 28 for the columns; the first keeps its full width, the second takes the rest.
        #expect(table.columnWidths == [8, 20])
        #expect(table.width <= 31)
        // 16 points of text in the second column: "short words in a" / "longer cell" breaks in two lines.
        #expect(table.rowHeights == [22])
    }

    @Test func columnsShareByTheirMaximumWhenEachWantsMore() {
        let cells = [["aaaa aaaa aaaa aaaa", "bb bb"]]
        let table = geometry(cells, available: 23)
        let total = table.columnWidths.reduce(0, +)
        let minimumFirst = 8.0
        let minimumSecond = 6.0
        #expect(total <= 20)
        #expect(table.columnWidths[0] >= minimumFirst)
        #expect(table.columnWidths[1] >= minimumSecond)
        // The first column wants 15 more points than its words, the second 3: it gets most of the room.
        let firstExtra = table.columnWidths[0] - minimumFirst
        let secondExtra = table.columnWidths[1] - minimumSecond
        #expect(firstExtra > secondExtra)
    }

    @Test func longWordsBreakWhenEvenTheirWordsDoNotFit() {
        let cells = [["abcdefghijklmnopqrst", "abcdefghij"]]
        let table = geometry(cells, available: 23)
        #expect(table.width <= 23)
        // 24 and 14 points wanted, 20 given: neither word fits half of it, so both columns take half.
        #expect(table.columnWidths == [10, 10])
        // 6 points of text: 20 characters take 4 lines, 10 take 2.
        #expect(table.rowHeights == [42])
    }

    @Test func wordsThatFitKeepTheirWidthWhileALongerOneBreaks() {
        let cells = [["abc", "abcdefghijklmnopqrst", "de"]]
        let table = geometry(cells, available: 30)
        // 26 points for the columns: the short words keep their 7 and 6, the long one takes the 13 left.
        #expect(table.columnWidths == [7, 13, 6])
    }

    @Test func theTableNeverExceedsItsRoomEvenWithManyColumns() {
        let row = Array(repeating: "abcdefghij", count: 12)
        let table = geometry([row], available: 40)
        #expect(table.width <= 40)
    }

    @Test func rowHeightsFollowTheirTallestCell() {
        let cells = [["a", "b"], ["one two three four", "c"]]
        let table = geometry(cells, available: 20)
        #expect(table.rowHeights[0] == 12)
        let second = table.rowHeights[1]
        #expect(second > 12)
    }

    @Test func emptyCellsTakeOneLine() {
        let table = geometry([["", ""]], available: 100)
        #expect(table.columnWidths == [4, 4])
        #expect(table.rowHeights == [12])
    }

    @Test func columnsAreFoundByTheirEdges() {
        let table = geometry([["ab", "cdef"]], available: 100)
        // Rule at 0, column 0 from 1 to 7, rule at 7, column 1 from 8 to 16, rule at 16.
        #expect(table.columnLeft(0) == 1)
        #expect(table.columnLeft(1) == 8)
        #expect(table.column(at: 3) == 0)
        #expect(table.column(at: 7.5) == 1)
        #expect(table.column(at: 12) == 1)
        #expect(table.column(at: -4) == 0)
        #expect(table.column(at: 40) == 1)
    }

    @Test func widthsAreWholePoints() {
        let cells = [["aaa aaaa aaaaa", "bb bbb", "c cc ccc cccc"]]
        let table = geometry(cells, available: 29.5)
        let whole = table.columnWidths.allSatisfy { $0 == $0.rounded() }
        #expect(whole)
        #expect(table.width <= 29.5)
    }

    @Test func cellsKnowWhereTheirTextSits() {
        let cells = [["h", "x"], ["a", "one two three four"]]
        let table = geometry(cells, available: 20)
        #expect(table.columnWidths == [5, 12])
        #expect(table.rowHeights == [12, 32])
        let wraps = table.wraps(row: 1, column: 1)
        let single = table.wraps(row: 1, column: 0)
        #expect(wraps)
        #expect(!single)
        // After the rule and the padding; one line centred in a row of three.
        #expect(table.textBox(row: 1, column: 1) == CGRect(x: 9, y: 2, width: 8, height: 30))
        #expect(table.textBox(row: 1, column: 0) == CGRect(x: 3, y: 12, width: 1, height: 10))
        let wrapped = table.textHeight(row: 1, column: 1)
        let header = table.textHeight(row: 0, column: 1)
        #expect(wrapped == 30)
        #expect(header == 10)
    }

    @Test func aClickInAWrappedCellFindsItsSourceCharacter() throws {
        let markdown = "| h | x |\n|---|---|\n| a | one two three four |\n"
        let cells = [["h", "x"], ["a", "one two three four"]]
        let content = try #require(Self.content(markdown))
        let table = geometry(cells, available: 20)
        let measure = CharacterMeasure(cells: cells)
        // Line two of the cell, "three", between its "r" and its first "e".
        let point = CGPoint(x: 9 + 2.5, y: 2 + 15)
        let found = try #require(table.source(in: content.rows, row: 1, at: point, locating: measure))
        let text = markdown as NSString
        let line = content.rowLines[1]
        let character = try #require(found.character)
        #expect(text.substring(with: NSRange(location: line + character, length: 1)) == "r")
        #expect(text.substring(with: NSRange(location: line + found.caret, length: 1)) == "e")
    }

    @Test func aClickBeyondTheGridGoesToTheNearestCell() throws {
        let markdown = "| h | x |\n|---|---|\n| a | b |\n"
        let cells = [["h", "x"], ["a", "b"]]
        let content = try #require(Self.content(markdown))
        let table = geometry(cells, available: 100)
        let found = try #require(table.source(
            in: content.rows, row: 1, at: CGPoint(x: 500, y: 6), locating: CharacterMeasure(cells: cells)))
        let text = markdown as NSString
        let line = content.rowLines[1]
        // After the "b".
        #expect(text.substring(with: NSRange(location: line + found.caret - 1, length: 1)) == "b")
        #expect(found.character == nil)
    }

    static func content(_ markdown: String) -> TableContent? {
        let source = SourceText(markdown)
        let tree = MarkdownParser().parse(source)
        let document = MarkdownDocument(text: source, tree: tree)
        let plan = StylePlanner().plan(document, tree: tree)
        guard let table = plan.tables.first else { return nil }
        return TableContent(table, plan: plan, text: markdown as NSString, isBroken: { _ in false })
    }
}
