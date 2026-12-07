import AnclaEditor
import AppKit

/// Turns a rendering into attributes on the text storage. It never changes a character and never registers undo:
/// attribute changes made directly on the storage are not undoable edits.
@MainActor
final class StyleApplier {
    var theme: ThemeAttributes {
        didSet {
            codeBlockParagraph = Self.codeBlockParagraph(theme)
            rowMeasures.removeAll()
            forgetTables()
        }
    }
    private var codeBlockParagraph: NSParagraphStyle
    /// The rendering whose attributes are on the text, for the parts applied so far.
    private(set) var rendering: EditorRendering?
    /// Where images come from; without it every image shows its alternative text.
    var images: ImageCache?
    /// The width of the text in the column, which an image never exceeds.
    var columnWidth: CGFloat = 600
    /// Pixels per point of the window's screen.
    var pixelScale: CGFloat = 2
    /// The characters on screen, or nil for all of them. When a table's columns move, only its rows there are lined
    /// up again at once; the others wait in `tableLines` for `refreshStaleTables`.
    var visibleCharacters: (@MainActor () -> NSRange?)?
    /// Called after a pass that leaves table rows lined up for an earlier layout.
    var onStaleTables: (@MainActor () -> Void)?
    /// `visibleCharacters` once a pass of `apply` asked for it; finding it costs a layout lookup.
    private var passVisibleRange: NSRange??
    /// Whether a pass of `apply` is running: only those leave rows for later.
    private var isApplying = false

    /// The characters on screen during a pass of `apply`, or nil for all of them.
    private var visibleRange: NSRange? {
        guard isApplying else { return nil }
        if let known = passVisibleRange { return known }
        let range = visibleCharacters?()
        passVisibleRange = .some(range)
        return range
    }
    /// The lines revealed when the rendering was applied.
    private var appliedRevealed = RevealedLines([])

    /// The tallest an image is drawn, in points.
    static let maxImageHeight: CGFloat = 800

    init(theme: ThemeAttributes) {
        self.theme = theme
        codeBlockParagraph = Self.codeBlockParagraph(theme)
    }

    /// Forgets the applied rendering, so the next one is applied to the whole text.
    func reset() {
        rendering = nil
        forgetTables()
    }

    /// Keeps `rendering` as the applied one without styling anything: the source view shows no styles.
    func adopt(_ rendering: EditorRendering) {
        self.rendering = rendering
        forgetTables()
    }

    /// Styles the paragraphs touched by `ranges` from `rendering`, in one editing pass, and keeps `rendering` as the
    /// applied one. `rendering` must describe the storage's current text.
    func apply(
        _ rendering: EditorRendering, revealed: RevealedLines, ranges: [UTF16Range], to storage: NSTextStorage
    ) {
        carryTables(from: self.rendering, to: rendering)
        defer { settleReshapedTables() }
        self.rendering = rendering
        appliedRevealed = revealed
        let text = storage.string as NSString
        guard text.length > 0, text.length == rendering.utf16Length else { return }
        // A code block's first and last drawn lines depend on its fences, so a change in one line restyles the
        // whole block. A table restyles only the changed rows, and lines up the others again when its columns move.
        var covered = ranges
        for run in rendering.plan.runs {
            guard case .codeBlock = run.role, ranges.contains(where: { $0.intersects(run.range) }) else { continue }
            covered.append(run.range)
        }
        let paragraphs = ParagraphRanges.covering(covered, in: text)
        guard !paragraphs.isEmpty else { return }
        isApplying = true
        passVisibleRange = nil
        storage.beginEditing()
        for paragraph in paragraphs {
            style(paragraph, rendering: rendering, revealed: revealed, text: text, storage: storage)
        }
        storage.endEditing()
        isApplying = false
        passVisibleRange = nil
        if !tablesAreLinedUp { onStaleTables?() }
    }

    /// The first marker that `location` ends or falls inside, past its first character.
    private static func marker(endingAt location: Int, in plan: StylePlan) -> Marker? {
        plan.markers.first { $0.range.location < location && location <= $0.range.end }
    }

    /// The ranges of the markers whose look differs between two sets of revealed lines.
    func markersChanging(from old: RevealedLines, to new: RevealedLines) -> [UTF16Range] {
        guard let rendering else { return [] }
        return Self.revealChanges(in: rendering, from: old, to: new)
    }

    /// The ranges of `rendering`'s markers whose look differs between two sets of revealed lines, and of the images
    /// that may be drawn whose lines were revealed or hidden: an image shows as text while its line is revealed.
    static func revealChanges(
        in rendering: EditorRendering, from old: RevealedLines, to new: RevealedLines
    ) -> [UTF16Range] {
        var ranges = rendering.plan.markers.compactMap { marker in
            let before = MarkerVisibility.visibility(of: marker, revealed: old)
            let after = MarkerVisibility.visibility(of: marker, revealed: new)
            return before == after ? nil : marker.range
        }
        for (position, image) in rendering.plan.images.enumerated()
        where image.isAlone && position < rendering.imagePaths.count && rendering.imagePaths[position] != nil {
            if old.intersects(image.range) != new.intersects(image.range) { ranges.append(image.range) }
        }
        return ranges
    }

    /// The ranges of the images of `rendering` that may be drawn and whose path passes `filter`.
    static func imageRanges(in rendering: EditorRendering, where filter: (String) -> Bool = { _ in true }) -> [UTF16Range] {
        rendering.plan.images.indices.compactMap { position in
            guard position < rendering.imagePaths.count, let path = rendering.imagePaths[position], filter(path)
            else { return nil }
            return rendering.plan.images[position].range
        }
    }

    /// The attributes for text typed at `location`: those of the character before it, unless that character is
    /// markup or there is none, then the base attributes. Text typed after a closing `)` or `*` is plain; text typed
    /// after the indent of indented code is code.
    /// `version` is the text's current version: the markers of an older rendering sit at stale offsets and are not
    /// consulted, so only hidden characters fall back to the base attributes until the new rendering arrives.
    func typingAttributes(
        at location: Int, in storage: NSTextStorage, version: Int
    ) -> [NSAttributedString.Key: Any] {
        guard location > 0, location <= storage.length else { return theme.base }
        var afterCodeIndent = false
        if let rendering, rendering.version == version, rendering.utf16Length == storage.length,
           let marker = Self.marker(endingAt: location, in: rendering.plan) {
            guard marker.kind == .codeIndent else { return theme.base }
            afterCodeIndent = true
        }
        var attributes = storage.attributes(at: location - 1, effectiveRange: nil)
        if afterCodeIndent {
            // The indent is hidden or muted; the code after it is in ink.
            attributes[.font] = theme.codeFont
            attributes[.foregroundColor] = theme.base[.foregroundColor]
        }
        if (attributes[.font] as? NSFont)?.pointSize ?? 1 < 1 || attributes[.foregroundColor] as? NSColor == .clear {
            return theme.base
        }
        attributes[.anclaLink] = nil
        attributes[.anclaTaskBox] = nil
        attributes[.kern] = nil
        return attributes
    }

    // MARK: Styling one paragraph range

    private func style(
        _ range: NSRange, rendering: EditorRendering, revealed: RevealedLines, text: NSString, storage: NSTextStorage
    ) {
        storage.setAttributes(theme.base, range: range)
        let plan = rendering.plan
        var listItems: [(prefix: UTF16Range, part: NSRange)] = []
        var codeBlocks: [(run: UTF16Range, language: String?)] = []
        var tables: Set<Int> = []
        var taskBoxes: [Int: Bool] = [:]
        var images: [Int] = []
        for run in plan.runs {
            guard let part = Self.clip(run.range, to: range) else { continue }
            switch run.role {
            case .listItem(let prefix):
                listItems.append((prefix, part))
            case .codeBlock(let language):
                codeBlocks.append((run.range, language))
                styleRun(run, part: part, rendering: rendering, storage: storage)
            case .tableRow(let table, _):
                tables.insert(table)
                styleRun(run, part: part, rendering: rendering, storage: storage)
            case .taskBox(let done):
                taskBoxes[run.range.location] = done
            case .image(let image):
                images.append(image)
            default:
                styleRun(run, part: part, rendering: rendering, storage: storage)
            }
        }
        var hidden: [NSRange] = []
        var replaced: [(marker: Marker, part: NSRange)] = []
        for marker in plan.markers {
            guard let part = Self.clip(marker.range, to: range) else { continue }
            switch MarkerVisibility.visibility(of: marker, revealed: revealed) {
            case .dimmed:
                storage.addAttribute(.foregroundColor, value: theme.muted, range: part)
            case .hidden:
                storage.addAttributes([.font: theme.hiddenFont, .foregroundColor: NSColor.clear], range: part)
                hidden.append(part)
            case .replaced:
                storage.addAttribute(.foregroundColor, value: NSColor.clear, range: part)
                replaced.append((marker, part))
            }
        }
        var drawnImages: [(line: NSRange, decoration: ImageDecoration)] = []
        for position in images where position < plan.images.count {
            let image = plan.images[position]
            if let decoration = drawableImage(position, rendering: rendering, revealed: revealed),
               image.range.end <= text.length {
                // The line holds only the image and blanks: all of it hides, and the image is drawn in its place.
                let line = text.paragraphRange(for: image.range.nsRange)
                storage.addAttributes([.font: theme.hiddenFont, .foregroundColor: NSColor.clear], range: line)
                hidden.append(line)
                drawnImages.append((line, decoration))
            } else if let alt = Self.clip(image.altRange, to: range) {
                storage.addAttribute(.foregroundColor, value: theme.muted, range: alt)
                convertFonts(in: alt, storage: storage, trait: .italicFontMask)
            }
        }
        collapseHiddenLines(hidden, text: text, storage: storage)
        for (line, decoration) in drawnImages {
            let style = theme.collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
            style.paragraphSpacingBefore = decoration.size.height + 2 * ImageDecoration.margin
            storage.addAttributes([.paragraphStyle: style, .anclaBlock: decoration], range: line)
        }
        // Measured once the markers are styled, so a hidden quote marker in the prefix takes no room.
        for (prefix, part) in listItems where prefix.length > 0 && prefix.end <= text.length {
            let width = storage.attributedSubstring(from: prefix.nsRange).size().width
            indent(part, storage: storage) { style in style.headIndent = max(style.headIndent, width) }
        }
        for block in codeBlocks {
            decorateCodeBlock(block.run, language: block.language, rendering: rendering, revealed: revealed,
                              within: range, text: text, storage: storage)
        }
        // The delimiter row has no run of its own: a range holding only it still lines its table up.
        for (index, table) in plan.tables.enumerated() where Self.clip(table.range, to: range) != nil {
            tables.insert(index)
        }
        for table in tables.sorted() where table < plan.tables.count {
            layOutTable(plan.tables[table], index: table, plan: plan, within: range, revealed: revealed, text: text,
                        storage: storage)
        }
        for (marker, part) in replaced {
            switch marker.kind {
            case .task:
                guard let done = taskBoxes[marker.range.location], marker.range.length == 3 else { continue }
                storage.addAttributes([
                    .anclaTaskBox: TaskBoxDecoration(isDone: done, border: theme.muted, fill: theme.ink),
                    .font: theme.taskBoxFont,
                ], range: part)
            case .thematicBreak:
                storage.addAttribute(
                    .anclaBlock, value: RuleDecoration(color: theme.rule), range: text.paragraphRange(for: part))
            default:
                break
            }
        }
    }

    // MARK: Blocks

    /// The image to draw for `plan.images[position]`, or nil while it shows as text: it is not alone on its line,
    /// is not a local raster file, its line is revealed, its header is not read yet (the cache then starts loading
    /// it), or the cache refuses it.
    private func drawableImage(
        _ position: Int, rendering: EditorRendering, revealed: RevealedLines
    ) -> ImageDecoration? {
        let image = rendering.plan.images[position]
        guard image.isAlone, position < rendering.imagePaths.count, let path = rendering.imagePaths[position],
              !revealed.intersects(image.range), let images
        else { return nil }
        guard let placement = images.placement(
            for: path, columnWidth: columnWidth, maxHeight: Self.maxImageHeight, scale: pixelScale)
        else { return nil }
        return ImageDecoration(path: path, size: placement.size, version: placement.version, cache: images)
    }

    /// Marks each line of the code block `run` inside `range`. The block's first and last drawn lines have room
    /// above and below; a hidden fence line is not drawn, so the room goes to the line next to it. The language
    /// shows on the first drawn line while the fences are hidden.
    private func decorateCodeBlock(
        _ run: UTF16Range, language: String?, rendering: EditorRendering, revealed: RevealedLines, within range: NSRange,
        text: NSString, storage: NSTextStorage
    ) {
        guard run.length > 0, run.end <= text.length else { return }
        let opening = text.paragraphRange(for: NSRange(location: run.location, length: 0))
        let closing = text.paragraphRange(for: NSRange(location: run.end - 1, length: 0))
        let block = NSRange(location: opening.location, length: NSMaxRange(closing) - opening.location)
        var first = opening
        var last = closing
        var fencesHidden = false
        for marker in Self.markers(in: block, of: rendering.plan) where marker.kind == .fence {
            guard MarkerVisibility.visibility(of: marker, revealed: revealed) == .hidden else { continue }
            fencesHidden = true
            if marker.range.location < NSMaxRange(opening) { first.location = NSMaxRange(opening) }
            if marker.range.location >= closing.location, closing.location > opening.location {
                last.location = closing.location - 1
            }
        }
        if first.location > last.location {
            // Nothing between hidden fences: the block is drawn on its fence lines.
            first = opening
            last = closing
        } else {
            first = text.paragraphRange(for: NSRange(location: first.location, length: 0))
            last = text.paragraphRange(for: NSRange(location: last.location, length: 0))
        }
        guard let part = Self.clip(UTF16Range(location: first.location, length: NSMaxRange(last) - first.location),
                                   to: range)
        else { return }
        var location = part.location
        while location < NSMaxRange(part) {
            let line = text.paragraphRange(for: NSRange(location: location, length: 0))
            let isFirst = line.location == first.location
            let isLast = line.location == last.location
            let decoration = CodeBlockDecoration(
                isFirst: isFirst, isLast: isLast, language: language, showsLanguage: fencesHidden,
                fill: theme.code, labelColor: theme.codeLabel)
            storage.addAttribute(.anclaBlock, value: decoration, range: line)
            if isFirst || isLast {
                indent(line, storage: storage) { style in
                    if isFirst { style.paragraphSpacingBefore = Self.codeBlockPadding }
                    if isLast { style.paragraphSpacing = Self.codeBlockPadding }
                }
            }
            location = NSMaxRange(line)
        }
    }

    /// The plan's markers that start inside `range`; the plan keeps them sorted by location.
    static func markers(in range: NSRange, of plan: StylePlan) -> ArraySlice<Marker> {
        let markers = plan.markers
        var low = 0
        var high = markers.count
        while low < high {
            let middle = (low + high) / 2
            if markers[middle].range.location < range.location { low = middle + 1 } else { high = middle }
        }
        var end = low
        while end < markers.count, markers[end].range.location < NSMaxRange(range) { end += 1 }
        return markers[low..<end]
    }

    static let codeBlockPadding: CGFloat = 12

    /// What a table's widths depend on. While a change leaves it as it was, only the restyled rows are kerned;
    /// otherwise every row is.
    private struct TableLayoutState: Equatable {
        let header: String
        let rows: Int
        let alignments: [ColumnAlignment]
        let columns: [Double]
        let tableWidth: CGFloat
    }

    /// One row of a laid-out table: its line, from the table's start, the kerning it takes, from the line's start,
    /// and its decoration (none for the delimiter row).
    private struct RowLines {
        let offset: Int
        let length: Int
        let kerning: [(location: Int, kern: Double)]
        let decoration: TableRowDecoration?
    }

    /// How a table is lined up, and which of its rows still carry an earlier layout.
    private final class TableLines {
        /// Where the table starts in the applied rendering.
        var start: Int
        let state: TableLayoutState
        let rows: [RowLines]
        var stale: IndexSet

        init(start: Int, state: TableLayoutState, rows: [RowLines], stale: IndexSet) {
            self.start = start
            self.state = state
            self.rows = rows
            self.stale = stale
        }

        func line(_ row: Int) -> NSRange { NSRange(location: start + rows[row].offset, length: rows[row].length) }

        /// The first row whose line ends after `location`; rows are in text order.
        func firstRow(endingAfter location: Int) -> Int {
            var low = 0
            var high = rows.count
            while low < high {
                let middle = (low + high) / 2
                if NSMaxRange(line(middle)) <= location { low = middle + 1 } else { high = middle }
            }
            return low
        }
    }

    /// The laid-out tables, by their index in the applied rendering's plan.
    private var tableLines: [Int: TableLines] = [:]
    /// Tables of the applied rendering whose rows may carry an earlier layout and that have not been laid out since:
    /// an edit in more than one place lost track of them.
    private var unknownTables: Set<Int> = []
    /// Tables carried over from the previous rendering whose length the edit changed: their rows sit at other
    /// offsets until the pass lays them out again.
    private var reshapedTables: Set<Int> = []

    /// Whether every table row is lined up for its table's current layout.
    var tablesAreLinedUp: Bool { unknownTables.isEmpty && !tableLines.values.contains { !$0.stale.isEmpty } }

    private func forgetTables() {
        tableLines = [:]
        unknownTables = []
        reshapedTables = []
    }

    /// A reshaped table that the pass did not lay out keeps no layout; with rows left stale it is checked again.
    private func settleReshapedTables() {
        for index in reshapedTables {
            if let lines = tableLines.removeValue(forKey: index), !lines.stale.isEmpty { unknownTables.insert(index) }
        }
        reshapedTables = []
    }

    /// Keeps what is known of the tables that `new` shares with `old`, under their index in `new`.
    private func carryTables(from old: EditorRendering?, to new: EditorRendering) {
        guard !tableLines.isEmpty || !unknownTables.isEmpty else { return }
        guard let old else { return forgetTables() }
        let newTables = new.plan.tables
        let matched = TableMatching.previousIndices(
            old: old.plan.tables.map(\.range), new: newTables.map(\.range),
            lengthChange: new.utf16Length - old.utf16Length)
        var carried: [Int: TableLines] = [:]
        var unknown: Set<Int> = []
        var kept: Set<Int> = []
        for (index, previous) in matched.enumerated() {
            guard let previous else { continue }
            kept.insert(previous)
            if unknownTables.contains(previous) { unknown.insert(index) }
            guard let lines = tableLines[previous] else { continue }
            lines.start = newTables[index].range.location
            carried[index] = lines
            // An edited table keeps its layout so that its widths are compared, and is laid out again by the pass.
            if newTables[index].range.length != old.plan.tables[previous].range.length { reshapedTables.insert(index) }
        }
        let lost = unknownTables.subtracting(kept).count
            + tableLines.filter { !kept.contains($0.key) && !$0.value.stale.isEmpty }.count
        if lost > 0 {
            // A table the edit changed is laid out again by this pass; any other one is checked by the refresh.
            for (index, previous) in matched.enumerated() where previous == nil { unknown.insert(index) }
        }
        tableLines = carried
        unknownTables = unknown
    }

    /// Lines up at most `limit` stale rows of one table, in one editing pass. Rows from `pageTop` on go first, then
    /// the rows above it from the closest up, so the lines laid out again to keep the page in place are few. Says
    /// whether rows are left, false also when the applied rendering no longer describes the text, and the characters
    /// of the rows written.
    func refreshStaleTables(limit: Int, pageTop: Int, in storage: NSTextStorage) -> (more: Bool, written: NSRange?) {
        guard let rendering, !tablesAreLinedUp else { return (false, nil) }
        let text = storage.string as NSString
        guard text.length == rendering.utf16Length else {
            forgetTables()
            return (false, nil)
        }
        let tables = rendering.plan.tables
        storage.beginEditing()
        defer { storage.endEditing() }
        if let index = unknownTables.min() {
            unknownTables.remove(index)
            // Laid out with no row on screen: every row is queued, and lined up batch by batch.
            if index < tables.count {
                layOutTable(tables[index], index: index, plan: rendering.plan, within: NSRange(location: 0, length: 0),
                            revealed: appliedRevealed, text: text, storage: storage, visible: NSRange(location: 0, length: 0))
            }
            // Nothing is written yet: an empty range at the end.
            return (!tablesAreLinedUp, NSRange(location: text.length, length: 0))
        }
        let stale = tableLines.filter { !$0.value.stale.isEmpty }.sorted { $0.key < $1.key }.map(\.value)
        var batch: (lines: TableLines, rows: [Int])?
        for lines in stale {
            let first = lines.firstRow(endingAfter: pageTop)
            let below = lines.stale[lines.stale.indexRange(in: first..<lines.rows.count)].prefix(limit)
            if !below.isEmpty {
                batch = (lines, Array(below))
                break
            }
        }
        if batch == nil, let lines = stale.last {
            batch = (lines, Array(lines.stale.reversed().prefix(limit)))
        }
        guard let (lines, rows) = batch else { return (false, nil) }
        var written: NSRange?
        for row in rows where writeRow(row, of: lines, restyled: false, storage: storage) {
            written = written.map { NSUnionRange($0, lines.line(row)) } ?? lines.line(row)
        }
        // Nothing written: an empty range at the end, below any line.
        return (!tablesAreLinedUp, written ?? NSRange(location: text.length, length: 0))
    }

    /// Lines up the stale rows that share a character with `range`.
    func refreshStaleTables(in range: NSRange, storage: NSTextStorage) {
        guard let rendering, !tableLines.isEmpty, storage.length == rendering.utf16Length else { return }
        var begun = false
        for lines in tableLines.values where !lines.stale.isEmpty {
            // From the first row that ends after the range's start, on while they start before its end.
            var row = lines.firstRow(endingAfter: range.location)
            while row < lines.rows.count, lines.line(row).location < NSMaxRange(range) {
                if lines.stale.contains(row) {
                    if !begun {
                        storage.beginEditing()
                        begun = true
                    }
                    writeRow(row, of: lines, restyled: false, storage: storage)
                }
                row += 1
            }
        }
        if begun { storage.endEditing() }
    }

    /// Lines up the columns of `table` with kerning, measured in the styled text, and marks its rows. Rows inside
    /// `range` were just restyled; the others keep their attributes. When the columns or the table's width change,
    /// the rows in `visible` are kerned again at once and the others are left stale, for `refreshStaleTables`.
    private func layOutTable(
        _ table: PlannedTable, index: Int, plan: StylePlan, within range: NSRange, revealed: RevealedLines,
        text: NSString, storage: NSTextStorage, visible: NSRange? = nil
    ) {
        let visible = visible ?? visibleRange
        guard table.cells.count == table.pipes.count, table.range.end <= text.length else { return }
        // Each cell's segment runs from the pipe before it to the pipe after it, blanks included.
        var rows: [(line: NSRange, segments: [(range: NSRange, pipeBefore: Int?)], isDelimiter: Bool)] = []
        for (cells, pipes) in zip(table.cells, table.pipes) {
            guard let firstCell = cells.first else { continue }
            let line = text.paragraphRange(for: NSRange(location: firstCell.location, length: 0))
            rows.append((line, cells.map { cell in
                let before = pipes.last { $0.end <= cell.location }
                let after = pipes.first { $0.location >= cell.end }
                let start = before?.end ?? cell.location
                let end = after?.location ?? cell.end
                return (NSRange(location: start, length: max(end - start, 0)), before?.location)
            }, false))
        }
        guard rows.count == table.cells.count else { return }
        // The delimiter row is lined up with the others, so it matches them while the caret reveals it. Hidden, its
        // characters are next to nothing wide and do not widen a column.
        if let header = table.cells.first?.first,
           let delimiter = Self.delimiterSegments(after: header.location, columns: table.cells[0].count, in: table,
                                                  text: text),
           let first = delimiter.first {
            let line = text.paragraphRange(for: NSRange(location: first.range.location, length: 0))
            rows.insert((line, delimiter, true), at: 1)
            if Self.contains(range, line) {
                // Revealed, it is set in the table's font; hidden characters keep the hidden font.
                storage.enumerateAttribute(.font, in: line) { value, part, _ in
                    guard (value as? NSFont)?.pointSize ?? 0 >= 1 else { return }
                    storage.addAttribute(.font, value: theme.codeFont, range: part)
                }
            }
        }
        let measures = rows.map { row in
            measure(row.line, segments: row.segments.map(\.range), markers: Self.markers(in: row.line, of: plan),
                    revealed: revealed, text: text, storage: storage)
        }
        let widths = measures.map { $0.segments.map(Double.init) }
        let padding = TableLayout.padding(widths: widths, alignments: table.alignments)
        var kerning: [[(location: Int, kern: Double)]] = []
        var tableWidth: CGFloat = 0
        for (rowIndex, row) in rows.enumerated() {
            var kerns: [Int: Double] = [:]
            for (column, segment) in row.segments.enumerated() {
                var pad = padding[rowIndex][column]
                // Dashes fill their cell from the left, whatever the column's alignment.
                if row.isDelimiter { pad = CellPadding(before: 0, after: pad.before + pad.after) }
                var after = pad.after
                if let pipe = segment.pipeBefore {
                    kerns[pipe, default: 0] += pad.before
                } else {
                    after += pad.before
                }
                let last = segment.range.length > 0 ? NSMaxRange(segment.range) - 1 : segment.pipeBefore
                if let last { kerns[last, default: 0] += after }
            }
            let positive = kerns.filter { $0.value > 0 && $0.key < text.length }
            kerning.append(positive.map { ($0.key, $0.value) })
            if !row.isDelimiter {
                tableWidth = max(tableWidth, measures[rowIndex].natural + CGFloat(positive.values.reduce(0, +)))
            }
        }
        var columns: [Double] = []
        for row in widths {
            for (column, width) in row.enumerated() {
                if column < columns.count { columns[column] = max(columns[column], width) } else { columns.append(width) }
            }
        }
        let state = TableLayoutState(
            header: text.substring(with: rows[0].line), rows: rows.count, alignments: table.alignments,
            columns: columns,
            tableWidth: tableWidth.rounded(.up))
        let previous = tableLines[index]
        let everyRow = previous?.state != state
        let tableStart = table.range.location
        var lined: [RowLines] = []
        var bodyRow = 0
        for (rowIndex, row) in rows.enumerated() {
            let decoration = row.isDelimiter ? nil : TableRowDecoration(
                isHeader: bodyRow == 0, tableWidth: state.tableWidth, fill: theme.code, rule: theme.rule)
            if !row.isDelimiter { bodyRow += 1 }
            lined.append(RowLines(
                offset: row.line.location - tableStart, length: row.line.length,
                kerning: kerning[rowIndex].map { ($0.location - row.line.location, $0.kern) }, decoration: decoration))
        }
        let lines = TableLines(start: tableStart, state: state, rows: lined,
                               stale: everyRow ? IndexSet() : previous?.stale ?? IndexSet())
        tableLines[index] = lines
        unknownTables.remove(index)
        reshapedTables.remove(index)
        for (rowIndex, row) in rows.enumerated() {
            let restyled = Self.contains(range, row.line)
            if restyled {
                // A collapsed (hidden) delimiter row keeps its style.
                let style = storage.attribute(.paragraphStyle, at: row.line.location, effectiveRange: nil)
                if ((style as? NSParagraphStyle)?.maximumLineHeight ?? 0) != theme.collapsedParagraph.maximumLineHeight {
                    storage.addAttribute(.paragraphStyle, value: theme.tableParagraph, range: row.line)
                }
                writeRow(rowIndex, of: lines, restyled: true, storage: storage)
            } else if everyRow {
                if let visible, NSIntersectionRange(visible, row.line).length == 0 {
                    lines.stale.insert(rowIndex)
                } else {
                    writeRow(rowIndex, of: lines, restyled: false, storage: storage)
                }
            }
        }
    }

    /// Gives row `index` of `lines` its kerning and decoration. A restyled row has neither yet; on any other row only
    /// what differs is written, since any write lays the row out again.
    /// Says whether it wrote anything.
    @discardableResult
    private func writeRow(_ index: Int, of lines: TableLines, restyled: Bool, storage: NSTextStorage) -> Bool {
        lines.stale.remove(index)
        let row = lines.rows[index]
        let line = lines.line(index)
        guard NSMaxRange(line) <= storage.length else { return false }
        var wrote = restyled
        if restyled {
            for (offset, kern) in row.kerning {
                storage.addAttribute(.kern, value: kern, range: NSRange(location: line.location + offset, length: 1))
            }
        } else {
            // A wider column changes one value per row.
            var wanted = Dictionary(uniqueKeysWithValues: row.kerning.map { (line.location + $0.location, $0.kern) })
            storage.enumerateAttribute(.kern, in: line) { value, part, _ in
                for location in part.location..<NSMaxRange(part) {
                    let current = (value as? NSNumber)?.doubleValue
                    if let kern = wanted.removeValue(forKey: location) {
                        if current != kern {
                            storage.addAttribute(.kern, value: kern, range: NSRange(location: location, length: 1))
                            wrote = true
                        }
                    } else if current != nil {
                        storage.removeAttribute(.kern, range: NSRange(location: location, length: 1))
                        wrote = true
                    }
                }
            }
            for (location, kern) in wanted {
                storage.addAttribute(.kern, value: kern, range: NSRange(location: location, length: 1))
                wrote = true
            }
        }
        guard let decoration = row.decoration else { return wrote }
        if restyled || !decoration.isEqual(storage.attribute(.anclaBlock, at: line.location, effectiveRange: nil)) {
            storage.addAttribute(.anclaBlock, value: decoration, range: line)
            wrote = true
        }
        return wrote
    }

    private static func contains(_ range: NSRange, _ line: NSRange) -> Bool {
        line.location >= range.location && NSMaxRange(line) <= NSMaxRange(range)
    }

    /// Widths of a table row's segments and of the whole row, before kerning.
    private struct RowMeasure {
        let segments: [CGFloat]
        let natural: CGFloat
    }

    /// Rows measured in their styled text, by their characters and the place and visibility of their markers: what
    /// their width depends on. The table's own markup is part of it: every pipe and the delimiter row are markers of
    /// their row's line, so revealing the table changes the key. A reference link whose definition appears or goes
    /// changes its markers, so its row is measured again. Typing in one cell measures that row only.
    private var rowMeasures: [String: RowMeasure] = [:]
    private static let rowMeasureLimit = 20_000

    private func measure(
        _ line: NSRange, segments: [NSRange], markers: ArraySlice<Marker>, revealed: RevealedLines, text: NSString,
        storage: NSTextStorage
    ) -> RowMeasure {
        var content = line
        while content.length > 0, [10, 13].contains(text.character(at: NSMaxRange(content) - 1)) {
            content.length -= 1
        }
        var key = text.substring(with: content)
        for marker in markers {
            let look: String
            switch MarkerVisibility.visibility(of: marker, revealed: revealed) {
            case .dimmed: look = "d"
            case .hidden: look = "h"
            case .replaced: look = "r"
            }
            key += "\u{0}\(marker.range.location - line.location),\(marker.range.length)\(look)"
        }
        if let known = rowMeasures[key] { return known }
        if rowMeasures.count >= Self.rowMeasureLimit { rowMeasures.removeAll(keepingCapacity: true) }
        func width(_ range: NSRange) -> CGFloat {
            guard range.length > 0 else { return 0 }
            // Kerning from an earlier layout is not part of the row's own width.
            let part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
            part.removeAttribute(.kern, range: NSRange(location: 0, length: part.length))
            return part.size().width
        }
        let measured = RowMeasure(segments: segments.map(width), natural: width(content))
        rowMeasures[key] = measured
        return measured
    }

    /// The cells of a table's delimiter row, the line after the header line, as segments between its pipes with the
    /// pipe before each. Nil when that line is not a delimiter row.
    private static func delimiterSegments(
        after headerLocation: Int, columns: Int, in table: PlannedTable, text: NSString
    ) -> [(range: NSRange, pipeBefore: Int?)]? {
        let header = text.paragraphRange(for: NSRange(location: headerLocation, length: 0))
        let line = text.paragraphRange(for: NSRange(location: NSMaxRange(header), length: 0))
        guard line.location == NSMaxRange(header), line.length > 0, NSMaxRange(line) <= table.range.end else {
            return nil
        }
        var end = NSMaxRange(line)
        while end > line.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
        let pipe = unichar(UInt8(ascii: "|"))
        let allowed: Set<unichar> = [pipe, unichar(UInt8(ascii: "-")), unichar(UInt8(ascii: ":")),
                                     unichar(UInt8(ascii: " ")), unichar(UInt8(ascii: "\t"))]
        var pipes: [Int] = []
        for location in line.location..<end {
            let character = text.character(at: location)
            guard allowed.contains(character) else { return nil }
            if character == pipe { pipes.append(location) }
        }
        var start = line.location
        while start < end, [32, 9].contains(text.character(at: start)) { start += 1 }
        var segments: [(range: NSRange, pipeBefore: Int?)] = []
        var segmentStart = start
        var pipeBefore: Int?
        for location in pipes {
            if location == start {
                segmentStart = location + 1
                pipeBefore = location
                continue
            }
            segments.append((NSRange(location: segmentStart, length: location - segmentStart), pipeBefore))
            segmentStart = location + 1
            pipeBefore = location
        }
        if segmentStart < end {
            segments.append((NSRange(location: segmentStart, length: end - segmentStart), pipeBefore))
        }
        guard !segments.isEmpty else { return nil }
        return Array(segments.prefix(columns))
    }

    private func styleRun(_ run: StyleRun, part: NSRange, rendering: EditorRendering, storage: NSTextStorage) {
        switch run.role {
        case .heading(let level):
            storage.addAttributes(
                [.font: theme.headingFont(level: level), .paragraphStyle: theme.headingParagraph(level: level)],
                range: part)
        case .emphasis:
            convertFonts(in: part, storage: storage, trait: .italicFontMask)
        case .strong:
            convertFonts(in: part, storage: storage, trait: .boldFontMask)
        case .strikethrough:
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: part)
        case .codeSpan:
            storage.addAttributes([.font: theme.codeFont, .anclaCodeSpan: theme.code], range: part)
        case .codeBlock:
            storage.addAttributes([.font: theme.codeFont, .paragraphStyle: codeBlockParagraph], range: part)
        case .tableRow:
            storage.addAttribute(.font, value: theme.codeFont, range: part)
        case .frontMatter:
            storage.addAttributes([.font: theme.codeFont, .foregroundColor: theme.muted], range: part)
        case .blockQuote:
            storage.addAttribute(.foregroundColor, value: theme.muted, range: part)
            convertFonts(in: part, storage: storage, trait: .italicFontMask)
            indent(part, storage: storage) { style in
                style.firstLineHeadIndent += 1.2 * self.theme.em
                style.headIndent += 1.2 * self.theme.em
            }
        case .link(let index):
            let broken = index < rendering.linkChecks.count && rendering.linkChecks[index]?.problem != nil
            let pattern: NSUnderlineStyle = broken ? [.single, .patternDot] : .single
            storage.addAttributes(
                [.underlineStyle: pattern.rawValue, .underlineColor: broken ? theme.amber : theme.muted,
                 .anclaLink: index],
                range: part)
        case .task(let done):
            if done { storage.addAttribute(.foregroundColor, value: theme.muted, range: part) }
        case .math, .thematicBreak, .image, .taskBox, .listItem:
            break
        }
    }

    private static func codeBlockParagraph(_ theme: ThemeAttributes) -> NSParagraphStyle {
        let style = ThemeAttributes.lineStyle(
            font: theme.codeFont, lineHeight: theme.bodyFont.pointSize * CGFloat(theme.theme.typography.lineHeight))
        style.firstLineHeadIndent = 16
        style.headIndent = 16
        style.tailIndent = -16
        return style
    }

    /// Gives every font in `range` the trait, keeping its family when the family has that face.
    private func convertFonts(in range: NSRange, storage: NSTextStorage, trait: NSFontTraitMask) {
        storage.enumerateAttribute(.font, in: range) { value, part, _ in
            guard let font = value as? NSFont, font.pointSize >= 1 else { return }
            storage.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: trait), range: part)
        }
    }

    /// Changes the paragraph style of each paragraph that `range` touches.
    private func indent(_ range: NSRange, storage: NSTextStorage, _ change: (NSMutableParagraphStyle) -> Void) {
        let paragraphs = (storage.string as NSString).paragraphRange(for: range)
        storage.enumerateAttribute(.paragraphStyle, in: paragraphs) { value, part, _ in
            let style = (value as? NSParagraphStyle ?? theme.bodyParagraph).mutableCopy() as! NSMutableParagraphStyle
            change(style)
            storage.addAttribute(.paragraphStyle, value: style, range: part)
        }
    }

    /// Lines made only of hidden characters, line break included, take no height.
    private func collapseHiddenLines(_ hidden: [NSRange], text: NSString, storage: NSTextStorage) {
        guard !hidden.isEmpty else { return }
        var merged: [NSRange] = []
        for range in hidden.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        for span in merged {
            var location = span.location
            while location < NSMaxRange(span) {
                let line = text.paragraphRange(for: NSRange(location: location, length: 0))
                if line.location >= span.location, NSMaxRange(line) <= NSMaxRange(span) {
                    storage.addAttribute(.paragraphStyle, value: theme.collapsedParagraph, range: line)
                }
                location = NSMaxRange(line)
            }
        }
    }

    // MARK: Ranges

    /// The part of `range` inside `bounds`, or nil when they share no character.
    static func clip(_ range: UTF16Range, to bounds: NSRange) -> NSRange? {
        let start = max(range.location, bounds.location)
        let end = min(range.end, NSMaxRange(bounds))
        return end > start ? NSRange(location: start, length: end - start) : nil
    }
}
