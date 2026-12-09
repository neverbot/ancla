import Foundation

/// A block that the page draws differently from its markdown, shown as markdown while the selection is in it: the
/// page frames it so the user sees which block they are editing.
public struct FramedBlock: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A code block, which keeps its own fill and gets the frame's border only.
        case code
        case table, math, frontMatter, image
    }

    /// The whole lines of the block, without the line break of its last line.
    public let lines: UTF16Range
    public let kind: Kind

    public init(lines: UTF16Range, kind: Kind) {
        self.lines = lines
        self.kind = kind
    }
}

public enum EditingFrame {
    /// The blocks of `plan` shown as markdown because `revealed` touches them, in text order: tables (unless
    /// `heldTables` holds every table's look: then those starting at its locations), code blocks, front matter,
    /// `$$` math on lines of their own, and images alone on their line that `isDrawn` says are drawn as pictures.
    /// Paragraphs, headings and lists show their markdown in place and are never framed.
    public static func blocks(
        in plan: StylePlan, text: NSString, revealed: RevealedLines, heldTables: Set<Int>? = nil,
        isDrawn: (Int) -> Bool
    ) -> [FramedBlock] {
        var found: [FramedBlock] = []
        func add(_ range: UTF16Range, _ kind: FramedBlock.Kind) {
            guard let lines = lines(of: range, in: text) else { return }
            found.append(FramedBlock(lines: lines, kind: kind))
        }
        for table in plan.tables {
            let shown = heldTables.map { $0.contains(table.range.location) } ?? revealed.intersects(table.revealRange)
            if shown { add(table.revealRange, .table) }
        }
        for run in plan.runs {
            switch run.role {
            case .codeBlock:
                if let lines = lines(of: run.range, in: text), revealed.intersects(lines) { add(run.range, .code) }
            case .frontMatter:
                if let lines = lines(of: run.range, in: text), revealed.intersects(lines) { add(run.range, .frontMatter) }
            case .math:
                guard isDisplayMath(run.range, in: text), let lines = lines(of: run.range, in: text),
                      revealed.intersects(lines)
                else { continue }
                add(run.range, .math)
            default:
                continue
            }
        }
        for (position, image) in plan.images.enumerated()
        where image.isAlone && isDrawn(position) && revealed.intersects(image.range) {
            add(image.range, .image)
        }
        return found.sorted { $0.lines.location < $1.lines.location }
    }

    /// The block of `blocks` that holds every line of `selected`, the selection's line ranges (line breaks
    /// included); none when the selection reaches past one block, into another block or the text around it.
    public static func editing(_ blocks: [FramedBlock], selected: [UTF16Range], text: NSString) -> [FramedBlock] {
        guard !selected.isEmpty else { return [] }
        let lineBreak: (unichar) -> Bool = { $0 == 10 || $0 == 13 }
        let spans = selected.map { range -> UTF16Range in
            var end = min(range.end, text.length)
            while end > range.location, lineBreak(text.character(at: end - 1)) { end -= 1 }
            return UTF16Range(location: range.location, length: max(end - range.location, 0))
        }
        let holding = blocks.first { block in
            spans.allSatisfy { $0.location >= block.lines.location && $0.end <= block.lines.end }
        }
        return holding.map { [$0] } ?? []
    }

    /// `blocks` moved by an edit that replaced the characters now at `edited`, changing the text's length by
    /// `delta`: blocks after it move, a block the edit falls in grows or shrinks with it, and a block the edit
    /// removed is dropped.
    public static func adjusted(_ blocks: [FramedBlock], forEdit edited: UTF16Range, delta: Int) -> [FramedBlock] {
        blocks.compactMap { block in
            let lines = block.lines.adjusted(forEdit: edited, delta: delta)
            return lines.length > 0 ? FramedBlock(lines: lines, kind: block.kind) : nil
        }
    }

    /// Whether the math span `range` opens with `$$` and has its lines to itself.
    static func isDisplayMath(_ range: UTF16Range, in text: NSString) -> Bool {
        guard range.length >= 4, range.end <= text.length else { return false }
        let dollar = unichar(UInt8(ascii: "$"))
        guard text.character(at: range.location) == dollar, text.character(at: range.location + 1) == dollar
        else { return false }
        let blank: (unichar) -> Bool = { $0 == 32 || $0 == 9 }
        let lineBreak: (unichar) -> Bool = { $0 == 10 || $0 == 13 }
        var before = range.location
        while before > 0, blank(text.character(at: before - 1)) { before -= 1 }
        var after = range.end
        while after < text.length, blank(text.character(at: after)) { after += 1 }
        let startsLine = before == 0 || lineBreak(text.character(at: before - 1))
        let endsLine = after == text.length || lineBreak(text.character(at: after))
        return startsLine && endsLine
    }

    /// The lines `range` touches, without the line break of the last one; nil for an empty range or one past the
    /// text.
    static func lines(of range: UTF16Range, in text: NSString) -> UTF16Range? {
        var end = min(range.end, text.length)
        let lineBreak: (unichar) -> Bool = { $0 == 10 || $0 == 13 }
        while end > range.location, lineBreak(text.character(at: end - 1)) { end -= 1 }
        guard range.location < text.length, end > range.location else { return nil }
        let first = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        var last = NSMaxRange(text.lineRange(for: NSRange(location: end - 1, length: 0)))
        while last > end, lineBreak(text.character(at: last - 1)) { last -= 1 }
        return UTF16Range(location: first, length: last - first)
    }
}

extension PlannedTable {
    /// The range whose lines reveal the table when the selection touches them: the table without its last line
    /// break.
    public var revealRange: UTF16Range {
        UTF16Range(location: range.location, length: rows.last.map { $0.end - range.location } ?? range.length)
    }
}
