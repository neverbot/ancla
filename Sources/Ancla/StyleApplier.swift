import AnclaDiagrams
import AnclaEditor
import AnclaMath
import AppKit

/// Turns a rendering into attributes on the text storage. It never changes a character and never registers undo:
/// attribute changes made directly on the storage are not undoable edits.
@MainActor
final class StyleApplier {
    var theme: ThemeAttributes {
        didSet {
            codeBlockParagraph = Self.codeBlockParagraph(theme)
            diagramStyle = Self.diagramStyle(theme)
            themeGeneration += 1
        }
    }
    /// The colours, font and text size diagrams are drawn in, from the theme.
    private(set) var diagramStyle: DiagramStyle
    private var codeBlockParagraph: NSParagraphStyle
    /// The rendering whose attributes are on the text, for the parts applied so far.
    private(set) var rendering: EditorRendering?
    /// Where images come from; without it every image shows its alternative text.
    var images: ImageCache?
    /// What typesets formulas; without it every formula shows as written.
    var math: MathRenderer? = MathRenderer.shared
    /// What lays out diagrams; without it every diagram shows as written.
    var diagrams: DiagramCache?
    /// The width of the text in the column, which an image or a table never exceeds.
    var columnWidth: CGFloat = 600
    /// Pixels per point of the window's screen.
    var pixelScale: CGFloat = 2

    /// The tallest an image is drawn, in points.
    static let maxImageHeight: CGFloat = 800

    init(theme: ThemeAttributes) {
        self.theme = theme
        codeBlockParagraph = Self.codeBlockParagraph(theme)
        diagramStyle = Self.diagramStyle(theme)
    }

    /// The size of diagram labels relative to the code font.
    static let diagramTextScale: CGFloat = 0.85

    /// Diagrams take the page's colours and the code font, labels a step smaller than code.
    private static func diagramStyle(_ theme: ThemeAttributes) -> DiagramStyle {
        DiagramStyle(palette: theme.palette, variant: theme.variant, fontFamily: theme.codeFont.familyName,
                     textSize: Double(theme.codeFont.pointSize * diagramTextScale))
    }

    /// Forgets the applied rendering, so the next one is applied to the whole text.
    func reset() {
        rendering = nil
    }

    /// Keeps `rendering` as the applied one without styling anything: the source view shows no styles.
    func adopt(_ rendering: EditorRendering) {
        self.rendering = rendering
    }

    /// Styles the paragraphs touched by `ranges` from `rendering`, in one editing pass, and keeps `rendering` as the
    /// applied one. `rendering` must describe the storage's current text.
    func apply(
        _ rendering: EditorRendering, revealed: RevealedLines, ranges: [UTF16Range], to storage: NSTextStorage
    ) {
        self.rendering = rendering
        let text = storage.string as NSString
        guard text.length > 0, text.length == rendering.utf16Length else { return }
        // A code block's first and last drawn lines depend on its fences, so a change in one line restyles the
        // whole block. A table drawn as a grid is laid out from all of its rows, so a change in one restyles all of
        // them; a table shown as its rows restyles only the changed ones.
        // Both also leave room around themselves unless the line next to them is blank, so a change in that line
        // restyles them too.
        var covered = ranges
        for run in rendering.plan.runs {
            guard case .codeBlock = run.role else { continue }
            let reach = Self.withNeighbourLines(run.range, in: text)
            if ranges.contains(where: { $0.intersects(reach) }) { covered.append(run.range) }
        }
        for table in rendering.plan.tables where !showsRows(table, revealed: revealed) {
            let reach = Self.withNeighbourLines(table.range, in: text)
            if ranges.contains(where: { $0.intersects(reach) }) { covered.append(table.range) }
        }
        // A formula is drawn from all of its characters, which may span lines.
        for math in rendering.plan.math where ranges.contains(where: { $0.intersects(math.range) }) {
            covered.append(math.range)
        }
        for diagram in rendering.plan.diagrams where ranges.contains(where: { $0.intersects(diagram.range) }) {
            covered.append(diagram.range)
        }
        let paragraphs = ParagraphRanges.covering(covered, in: text)
        guard !paragraphs.isEmpty else { return }
        storage.beginEditing()
        for paragraph in paragraphs {
            style(paragraph, rendering: rendering, revealed: revealed, text: text, storage: storage)
        }
        storage.endEditing()
        keepShownTables(rendering, revealed: revealed, storage: storage)
    }

    /// While set, every table keeps the look it had: those starting at these locations show as their rows, the
    /// others as grids. Set while the mouse selects, when the text does not change.
    var heldTables: Set<Int>?

    /// Whether `table` shows as its rows: while the selection touches it, or while it is held so.
    private func showsRows(_ table: PlannedTable, revealed: RevealedLines) -> Bool {
        if let heldTables { return heldTables.contains(table.range.location) }
        return revealed.intersects(Self.owner(of: table))
    }

    /// The locations of the tables of `rendering` shown as their rows for `revealed`.
    func tablesShownAsRows(in rendering: EditorRendering, revealed: RevealedLines) -> Set<Int> {
        Set(rendering.plan.tables.filter { showsRows($0, revealed: revealed) }.map(\.range.location))
    }

    /// The range whose lines reveal a table when the selection touches them: the table without its last line break.
    static func owner(of table: PlannedTable) -> UTF16Range {
        table.revealRange
    }

    /// The first marker that `location` ends or falls inside, past its first character.
    private static func marker(endingAt location: Int, in plan: StylePlan) -> Marker? {
        plan.markers.first { $0.range.location < location && location <= $0.range.end }
    }

    /// The ranges of the markers whose look differs between two sets of revealed lines.
    func markersChanging(from old: RevealedLines, to new: RevealedLines) -> [UTF16Range] {
        guard let rendering else { return [] }
        return Self.revealChanges(in: rendering, from: old, to: new, heldTables: heldTables)
    }

    /// The ranges of `rendering`'s markers whose look differs between two sets of revealed lines, and of the images
    /// that may be drawn and the tables whose lines were revealed or hidden: an image shows as text while its line
    /// is revealed, a table as its rows while the selection touches any of them, unless `heldTables` holds every
    /// table's look. Markers inside tables are left out: a grid hides them and rows always show them.
    static func revealChanges(
        in rendering: EditorRendering, from old: RevealedLines, to new: RevealedLines, heldTables: Set<Int>?
    ) -> [UTF16Range] {
        let tables = rendering.plan.tables
        var nextTable = 0
        var ranges = rendering.plan.markers.compactMap { marker -> UTF16Range? in
            while nextTable < tables.count, tables[nextTable].range.end <= marker.range.location { nextTable += 1 }
            if nextTable < tables.count, tables[nextTable].range.location <= marker.range.location { return nil }
            let before = MarkerVisibility.visibility(of: marker, revealed: old)
            let after = MarkerVisibility.visibility(of: marker, revealed: new)
            return before == after ? nil : marker.range
        }
        for (position, image) in rendering.plan.images.enumerated()
        where image.isAlone && position < rendering.imagePaths.count && rendering.imagePaths[position] != nil {
            if old.intersects(image.range) != new.intersects(image.range) { ranges.append(image.range) }
        }
        for table in tables where heldTables == nil {
            let owner = owner(of: table)
            if old.intersects(owner) != new.intersects(owner) { ranges.append(table.range) }
        }
        nextTable = 0
        for math in rendering.plan.math {
            while nextTable < tables.count, tables[nextTable].range.end <= math.range.location { nextTable += 1 }
            if nextTable < tables.count, tables[nextTable].range.location <= math.range.location { continue }
            if old.intersects(math.range) != new.intersects(math.range) { ranges.append(math.range) }
        }
        for diagram in rendering.plan.diagrams where old.intersects(diagram.range) != new.intersects(diagram.range) {
            ranges.append(diagram.range)
        }
        return ranges
    }

    /// The ranges of the diagram blocks of `rendering` whose source passes `filter`; drawn diagrams are scaled to
    /// the column's width.
    static func diagramRanges(
        in rendering: EditorRendering, text: NSString, where filter: (String) -> Bool = { _ in true }
    ) -> [UTF16Range] {
        rendering.plan.diagrams.compactMap { diagram in
            guard diagram.source.end <= text.length, filter(text.substring(with: diagram.source.nsRange)) else {
                return nil
            }
            return diagram.range
        }
    }

    /// The ranges of the formulas of `rendering` drawn as blocks, which are scaled to the column's width.
    static func mathBlockRanges(in rendering: EditorRendering) -> [UTF16Range] {
        rendering.plan.math.filter(\.isBlock).map(\.range)
    }

    /// The ranges of the tables of `rendering`, which are laid out for the column's width.
    static func tableRanges(in rendering: EditorRendering) -> [UTF16Range] {
        rendering.plan.tables.map(\.range)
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
        attributes[.anclaMath] = nil
        attributes[.anclaTaskBox] = nil
        attributes[.anclaBullet] = nil
        return attributes
    }

    // MARK: Styling one paragraph range

    private func style(
        _ range: NSRange, rendering: EditorRendering, revealed: RevealedLines, text: NSString, storage: NSTextStorage
    ) {
        storage.setAttributes(theme.base, range: range)
        let plan = rendering.plan
        // Tables in this range shown as their rows (`source`) or drawn as a grid.
        var sourceTables: [UTF16Range] = []
        var gridTables: [Int] = []
        for (index, table) in plan.tables.enumerated() where Self.clip(table.range, to: range) != nil {
            if showsRows(table, revealed: revealed) {
                sourceTables.append(table.range)
                // Every line of the table in the code font, the delimiter row's included.
                if let part = Self.clip(Self.lines(of: table.range, in: text), to: range) {
                    storage.addAttribute(.font, value: theme.codeFont, range: part)
                }
            } else {
                gridTables.append(index)
            }
        }
        let mathBlocks = drawableMathBlocks(in: range, plan: plan, revealed: revealed, text: text)
        let drawnFences = Set(mathBlocks.filter { $0.math.kind == .fenced }.map(\.math.range.location))
        let diagramBlocks = self.diagramBlocks(in: range, plan: plan, revealed: revealed, text: text)
        var drawnDiagrams: [(diagram: PlannedDiagram, decoration: DiagramDecoration)] = []
        var notices: [Int: BlockNotice] = [:]
        for (diagram, look) in diagramBlocks {
            switch look {
            case .drawn(let decoration): drawnDiagrams.append((diagram, decoration))
            case .notice(let notice): notices[diagram.range.location] = notice
            }
        }
        let drawnDiagramFences = Set(drawnDiagrams.map(\.diagram.range.location))
        var listItems: [(prefix: UTF16Range, part: NSRange)] = []
        var codeBlocks: [(run: UTF16Range, language: String?)] = []
        var taskBoxes: [Int: Bool] = [:]
        var images: [Int] = []
        // A grid hides every character of its table: inside one only links are styled, for clicks in cells.
        let grids = gridTables.map { plan.tables[$0].range }
        let inGrid = { (inner: UTF16Range) in grids.contains { $0.location <= inner.location && inner.end <= $0.end } }
        for run in plan.runs {
            guard let part = Self.clip(run.range, to: range) else { continue }
            if !grids.isEmpty, inGrid(run.range) {
                if case .link = run.role { styleRun(run, part: part, rendering: rendering, storage: storage) }
                continue
            }
            switch run.role {
            case .listItem(let prefix):
                listItems.append((prefix, part))
            case .codeBlock(let language):
                // A `math` block drawn as a formula, or a `mermaid` block drawn as a diagram, is not drawn as code.
                if drawnFences.contains(run.range.location) || drawnDiagramFences.contains(run.range.location) {
                    continue
                }
                codeBlocks.append((run.range, language))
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
            guard let part = Self.clip(marker.range, to: range), grids.isEmpty || !inGrid(marker.range) else { continue }
            // A table shown as its rows shows all of its markup.
            let inSource = sourceTables.contains { $0.location <= marker.range.location && marker.range.end <= $0.end }
            switch inSource ? .dimmed : MarkerVisibility.visibility(of: marker, revealed: revealed) {
            case .dimmed:
                storage.addAttribute(.foregroundColor, value: theme.muted, range: part)
            case .hidden:
                storage.addAttributes(theme.hidden, range: part)
                if marker.kind == .code {
                    // A hidden backtick keeps room for the padding of the code's background.
                    storage.addAttribute(.kern, value: BlockLayoutFragment.codeSpanPadding,
                                         range: NSRange(location: NSMaxRange(part) - 1, length: 1))
                }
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
                storage.addAttributes(theme.hidden, range: line)
                hidden.append(line)
                drawnImages.append((line, decoration))
            } else if let alt = Self.clip(image.altRange, to: range) {
                storage.addAttribute(.foregroundColor, value: theme.muted, range: alt)
                convertFonts(in: alt, storage: storage, trait: .italicFontMask)
            }
        }
        var drawnMath: [(line: NSRange, decoration: DisplayMathDecoration)] = []
        for (math, rendered) in mathBlocks {
            // Every line of the block hides, and the formula is drawn above the first.
            let lines = text.paragraphRange(for: math.range.nsRange)
            storage.addAttributes(theme.hidden, range: lines)
            hidden.append(lines)
            let scale = rendered.scale(toFit: columnWidth)
            let decoration = DisplayMathDecoration(math: rendered, scale: scale, margin: Self.mathBlockMargin * theme.em)
            drawnMath.append((text.paragraphRange(for: NSRange(location: lines.location, length: 0)), decoration))
        }
        var diagramLines: [(line: NSRange, decoration: DiagramDecoration)] = []
        for (diagram, decoration) in drawnDiagrams {
            // Every line of the block hides, and the diagram is drawn above the first.
            let lines = text.paragraphRange(for: diagram.range.nsRange)
            storage.addAttributes(theme.hidden, range: lines)
            hidden.append(lines)
            diagramLines.append((text.paragraphRange(for: NSRange(location: lines.location, length: 0)), decoration))
        }
        drawInlineMath(in: range, plan: plan, revealed: revealed, text: text, storage: storage,
                       skipping: grids.isEmpty ? nil : inGrid)
        collapseHiddenLines(hidden, text: text, storage: storage)
        for (line, decoration) in drawnMath {
            let style = theme.collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
            style.paragraphSpacingBefore = decoration.room
            storage.addAttributes([.paragraphStyle: style, .anclaBlock: decoration], range: line)
        }
        for (line, decoration) in diagramLines {
            let style = theme.collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
            style.paragraphSpacingBefore = decoration.room
            storage.addAttributes([.paragraphStyle: style, .anclaBlock: decoration], range: line)
        }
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
            decorateCodeBlock(block.run, language: block.language, notice: notices[block.run.location],
                              rendering: rendering, revealed: revealed, within: range, text: text, storage: storage)
        }
        for index in gridTables {
            drawTable(plan.tables[index], at: index, rendering: rendering, text: text, storage: storage)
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
            case .list:
                storage.addAttribute(.anclaBullet, value: BulletDecoration(color: theme.muted), range: part)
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
        _ run: UTF16Range, language: String?, notice: BlockNotice? = nil, rendering: EditorRendering,
        revealed: RevealedLines, within range: NSRange, text: NSString, storage: NSTextStorage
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
        // A block written right against a line of text keeps the room a blank line would leave.
        let above = Self.blankBefore(opening, in: text) ? 0 : theme.blankLine
        let below = Self.blankAfter(closing, in: text) ? 0 : theme.blankLine
        var location = part.location
        while location < NSMaxRange(part) {
            let line = text.paragraphRange(for: NSRange(location: location, length: 0))
            let isFirst = line.location == first.location
            let isLast = line.location == last.location
            let decoration = CodeBlockDecoration(
                isFirst: isFirst, isLast: isLast, language: language, showsLanguage: fencesHidden,
                fill: theme.code, labelColor: theme.codeLabel, notice: isLast ? notice : nil,
                marginAbove: above, marginBelow: below)
            storage.addAttribute(.anclaBlock, value: decoration, range: line)
            if isFirst || isLast {
                indent(line, storage: storage) { style in
                    if isFirst { style.paragraphSpacingBefore = above + Self.codeBlockPadding }
                    if isLast { style.paragraphSpacing = Self.codeBlockPadding + (notice?.room ?? 0) + below }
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

    /// Whether the line before `line` holds only blanks and quote markers, or `line` starts the note.
    static func blankBefore(_ line: NSRange, in text: NSString) -> Bool {
        guard line.location > 0 else { return true }
        return isBlank(text.paragraphRange(for: NSRange(location: line.location - 1, length: 0)), in: text)
    }

    /// Whether the line after `line` holds only blanks and quote markers, or `line` ends the note.
    static func blankAfter(_ line: NSRange, in text: NSString) -> Bool {
        let end = NSMaxRange(line)
        guard end < text.length else { return true }
        return isBlank(text.paragraphRange(for: NSRange(location: end, length: 0)), in: text)
    }

    private static func isBlank(_ line: NSRange, in text: NSString) -> Bool {
        for index in line.location..<NSMaxRange(line) {
            switch text.character(at: index) {
            case 0x20, 0x09, 0x0A, 0x0D, 0x3E: continue // space, tab, line breaks, `>`
            default: return false
            }
        }
        return true
    }

    /// `range` with the whole line before it and the whole line after it.
    static func withNeighbourLines(_ range: UTF16Range, in text: NSString) -> UTF16Range {
        let lines = Self.lines(of: range, in: text)
        let start = lines.location > 0 ? text.paragraphRange(for: NSRange(location: lines.location - 1, length: 0)).location : 0
        let end = lines.end < text.length ? NSMaxRange(text.paragraphRange(for: NSRange(location: lines.end, length: 0)))
            : lines.end
        return UTF16Range(location: start, length: end - start)
    }

    // MARK: Math

    /// Space above and below a formula drawn as a block, in ems of body text.
    static let mathBlockMargin: CGFloat = 0.5

    /// The formulas drawn as blocks whose lines lie in `range`, typeset: `$$` math with its lines to itself and
    /// `math` blocks, outside the selection's lines and outside quotes and lists' markers, that the renderer can
    /// typeset. Formulas it cannot typeset show as they are written.
    private func drawableMathBlocks(
        in range: NSRange, plan: StylePlan, revealed: RevealedLines, text: NSString
    ) -> [(math: PlannedMath, rendered: RenderedMath)] {
        guard let renderer = math, !plan.math.isEmpty else { return [] }
        var found: [(math: PlannedMath, rendered: RenderedMath)] = []
        let family = theme.theme.typography.math
        let size = renderer.size(matching: theme.bodyFont, family: family)
        for math in plan.math where math.isBlock {
            guard math.range.location >= range.location, math.range.end <= NSMaxRange(range), math.range.end <= text.length,
                  !revealed.intersects(math.range), Self.startsItsLine(math.range, in: text)
            else { continue }
            let source = text.substring(with: math.source.nsRange)
            guard let rendered = renderer.render(source, family: family, size: size, color: theme.ink, display: true)
            else { continue }
            found.append((math, rendered))
        }
        return found
    }

    // MARK: Diagrams

    /// Space above and below a diagram drawn as a block, in ems of body text.
    static let diagramMargin: CGFloat = 0.5
    /// The size of the notice under a diagram shown as written, relative to the body text.
    static let noticeScale: CGFloat = 0.85

    private enum DiagramLook {
        /// Drawn, or its room kept while it is laid out again.
        case drawn(DiagramDecoration)
        /// Shown as written, with the reason under it.
        case notice(BlockNotice)
    }

    /// The `mermaid` blocks whose lines lie in `range`, outside the selection's lines and outside quotes and lists'
    /// markers, and how each shows: drawn, or as written with the reason. A diagram being laid out for the first
    /// time is left out, and shows as written until it is ready; one laid out before in another look keeps its
    /// room meanwhile.
    private func diagramBlocks(
        in range: NSRange, plan: StylePlan, revealed: RevealedLines, text: NSString
    ) -> [(diagram: PlannedDiagram, look: DiagramLook)] {
        guard let cache = diagrams, !plan.diagrams.isEmpty else { return [] }
        var found: [(diagram: PlannedDiagram, look: DiagramLook)] = []
        let margin = Self.diagramMargin * theme.em
        for diagram in plan.diagrams {
            guard diagram.range.location >= range.location, diagram.range.end <= NSMaxRange(range),
                  diagram.range.end <= text.length, diagram.source.end <= text.length,
                  !revealed.intersects(diagram.range), Self.startsItsLine(diagram.range, in: text)
            else { continue }
            let source = text.substring(with: diagram.source.nsRange)
            switch cache.placement(for: source, style: diagramStyle) {
            case .drawn(let rendered):
                let size = Self.fitted(rendered.size, columnWidth: columnWidth)
                found.append((diagram, .drawn(DiagramDecoration(diagram: rendered, size: size, margin: margin))))
            case .pending(let size?):
                let size = Self.fitted(size, columnWidth: columnWidth)
                found.append((diagram, .drawn(DiagramDecoration(diagram: nil, size: size, margin: margin))))
            case .pending(nil):
                continue
            case .failed(let failure):
                let font = theme.bodyFont.withSize(theme.bodyFont.pointSize * Self.noticeScale)
                let notice = BlockNotice(text: Localized.diagramFailure(failure), font: font, color: theme.muted)
                found.append((diagram, .notice(notice)))
            }
        }
        return found
    }

    /// `size` scaled down to fit `columnWidth`, never up.
    private static func fitted(_ size: CGSize, columnWidth: CGFloat) -> CGSize {
        let scale = Diagrams.scale(width: size.width, toFit: columnWidth)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }

    /// Whether only blanks come before `range` on its first line: a block inside a quote or after a list marker
    /// keeps that markup on its lines, and is not drawn as a formula.
    private static func startsItsLine(_ range: UTF16Range, in text: NSString) -> Bool {
        var index = range.location
        while index > 0 {
            let character = text.character(at: index - 1)
            if character == 10 || character == 13 { return true }
            if character != 32 && character != 9 { return false }
            index -= 1
        }
        return true
    }

    /// Draws each formula of `range` that sits inside a line (`$…$`, and `$$…$$` among other text) in that line, outside the selection's lines and outside `skipping`
    /// (tables drawn as grids), at the size and colour of the text it sits in: its characters hide, the first keeps
    /// the formula's width as kerning, and a paragraph whose lines are too short for a formula gets taller lines.
    private func drawInlineMath(
        in range: NSRange, plan: StylePlan, revealed: RevealedLines, text: NSString, storage: NSTextStorage,
        skipping: ((UTF16Range) -> Bool)?
    ) {
        guard let renderer = math, !plan.math.isEmpty else { return }
        let family = theme.theme.typography.math
        // The tallest formula drawn in each paragraph, by the paragraph's start.
        var tallest: [Int: (ascent: CGFloat, descent: CGFloat, font: NSFont)] = [:]
        for math in plan.math where math.kind == .inline {
            guard math.range.location >= range.location, math.range.end <= NSMaxRange(range),
                  math.range.end <= text.length, math.range.length > 0,
                  !revealed.intersects(math.range), skipping?(math.range) != true
            else { continue }
            guard let font = storage.attribute(.font, at: math.range.location, effectiveRange: nil) as? NSFont,
                  font.pointSize >= 1,
                  let color = storage.attribute(.foregroundColor, at: math.range.location, effectiveRange: nil) as? NSColor,
                  color != .clear
            else { continue }
            let source = text.substring(with: math.source.nsRange)
            let size = renderer.size(matching: font, family: family)
            guard let rendered = renderer.render(source, family: family, size: size, color: color, display: false)
            else { continue }
            let part = math.range.nsRange
            storage.addAttributes(theme.hidden, range: part)
            storage.addAttribute(.anclaMath, value: InlineMathDecoration(math: rendered), range: part)
            storage.addAttribute(.kern, value: rendered.width + 2 * InlineMathDecoration.padding,
                                 range: NSRange(location: part.location, length: 1))
            let paragraph = text.paragraphRange(for: NSRange(location: part.location, length: 0)).location
            let known = tallest[paragraph]
            tallest[paragraph] = (max(known?.ascent ?? 0, rendered.ascent), max(known?.descent ?? 0, rendered.descent),
                                  known?.font ?? font)
        }
        for (paragraph, needed) in tallest {
            makeRoom(atParagraph: paragraph, ascent: needed.ascent, descent: needed.descent, font: needed.font,
                     storage: storage)
        }
    }

    /// Makes the lines of the paragraph starting at `paragraph` tall enough for a formula of `ascent` and `descent`
    /// on their baseline, letting it reach into half the blank space between lines: more room above comes from the
    /// line height, which TextKit adds above the text, and more room below from the spacing after the line.
    private func makeRoom(
        atParagraph paragraph: Int, ascent: CGFloat, descent: CGFloat, font: NSFont, storage: NSTextStorage
    ) {
        guard paragraph < storage.length,
              let style = storage.attribute(.paragraphStyle, at: paragraph, effectiveRange: nil) as? NSParagraphStyle,
              style.minimumLineHeight > 0
        else { return }
        let fontDescent = abs(font.descender)
        let above = style.minimumLineHeight - fontDescent - font.leading + style.lineSpacing / 2
        let below = fontDescent + style.lineSpacing
        let extraAbove = max(0, ascent - above).rounded(.up)
        let extraBelow = max(0, descent - below).rounded(.up)
        guard extraAbove > 0 || extraBelow > 0 else { return }
        indent(NSRange(location: paragraph, length: 0), storage: storage) { style in
            if extraAbove > 0 {
                style.minimumLineHeight += extraAbove
                if style.maximumLineHeight > 0 { style.maximumLineHeight += extraAbove }
            }
            style.lineSpacing += extraBelow
        }
    }

    // MARK: Tables

    /// The laid-out tables, by the table's position in the applied plan: those the text shows as grids, and the
    /// last grid of a table shown as its rows. Decorations hold their tables weakly, so this keeps them alive.
    private var renderedTables: [Int: RenderedTable] = [:]
    /// Counts theme changes: a table laid out for an older theme is not reused.
    private var themeGeneration = 0

    /// The laid-out table for `key` in `available` points, for the table at `position` of the plan: the one already
    /// kept there or elsewhere when its cells, room and theme are the same, otherwise a new one.
    private func renderedTable(at position: Int, _ key: TableContent.LayoutKey, available: CGFloat) -> RenderedTable {
        let hash = key.hashValue
        let fits = { (grid: RenderedTable) in
            grid.contentHash == hash && grid.available == available && grid.themeGeneration == self.themeGeneration
                && grid.rows == key.rows && grid.alignments == key.alignments
        }
        if let grid = renderedTables[position], fits(grid) { return grid }
        let grid = renderedTables.values.first(where: fits)
            ?? RenderedTable(key, hash: hash, available: available, theme: theme, themeGeneration: themeGeneration)
        renderedTables[position] = grid
        return grid
    }

    /// Keeps, for each table of `rendering`, the grid the text shows for it, or its last grid while it shows as its
    /// rows; every other grid is let go.
    private func keepShownTables(_ rendering: EditorRendering, revealed: RevealedLines, storage: NSTextStorage) {
        var kept: [Int: RenderedTable] = [:]
        for (position, table) in rendering.plan.tables.enumerated() {
            guard let first = table.rows.first, first.location < storage.length else { continue }
            if let row = storage.attribute(.anclaBlock, at: first.location, effectiveRange: nil) as? TableRowDecoration,
               let grid = row.table {
                kept[position] = grid
            } else if showsRows(table, revealed: revealed), let grid = renderedTables[position] {
                kept[position] = grid
            }
        }
        renderedTables = kept
    }

    /// The whole lines `range` touches, line breaks included.
    private static func lines(of range: UTF16Range, in text: NSString) -> UTF16Range {
        let start = min(range.location, text.length)
        return UTF16Range(text.paragraphRange(for: NSRange(location: start, length: min(range.end, text.length) - start)))
    }

    /// Hides every character of `table` and draws it as a grid: each row's line takes no height of its own and
    /// leaves room above itself for its row of the grid; the delimiter row's line takes no room.
    private func drawTable(
        _ table: PlannedTable, at position: Int, rendering: EditorRendering, text: NSString, storage: NSTextStorage
    ) {
        guard table.range.end <= text.length, !table.rows.isEmpty else { return }
        let lines = Self.lines(of: table.range, in: text).nsRange
        // The grid starts where the header's text started: after a quote's indent or a list item's blanks.
        let header = text.paragraphRange(for: NSRange(location: table.range.location, length: 0))
        let style = storage.attribute(.paragraphStyle, at: header.location, effectiveRange: nil) as? NSParagraphStyle
        let prefix = NSRange(location: header.location, length: table.range.location - header.location)
        let indent = (style?.firstLineHeadIndent ?? 0)
            + (prefix.length > 0 ? storage.attributedSubstring(from: prefix).size().width : 0)
        let available = max(1, columnWidth - indent)
        let checks = rendering.linkChecks
        #if ANCLA_DEVELOPMENT
        let clock = ContinuousClock()
        var start = clock.now
        #endif
        let content = TableContent(table, plan: rendering.plan, text: text) { index in
            index < checks.count && checks[index]?.problem != nil
        }
        #if ANCLA_DEVELOPMENT
        PerfProbe.shared?.record("table content", clock.now - start)
        start = clock.now
        #endif
        let grid = renderedTable(at: position, content.layoutKey, available: available)
        #if ANCLA_DEVELOPMENT
        PerfProbe.shared?.record("table layout or lookup", clock.now - start)
        start = clock.now
        defer { PerfProbe.shared?.record("table attributes", clock.now - start) }
        #endif
        // Every line is set whole, in one write: hidden characters, no lines or backgrounds drawn under them. Links
        // are written back for clicks in cells.
        var links: [(range: NSRange, index: Any)] = []
        storage.enumerateAttribute(.anclaLink, in: lines) { value, range, _ in
            if let value { links.append((range, value)) }
        }
        // A table written right against a line of text keeps the room a blank line would leave.
        let headerLine = text.paragraphRange(for: NSRange(location: lines.location, length: 0))
        let lastLine = text.paragraphRange(for: NSRange(location: max(lines.location, NSMaxRange(lines) - 1), length: 0))
        let above = RenderedTable.margin + (Self.blankBefore(headerLine, in: text) ? 0 : theme.blankLine)
        let below = RenderedTable.margin + (Self.blankAfter(lastLine, in: text) ? 0 : theme.blankLine)
        let hidden = theme.hidden
        var styles: [CGFloat: NSParagraphStyle] = [:]
        var rows = content.rowLines.makeIterator()
        var nextRow = rows.next()
        var row = 0
        var location = lines.location
        while location < NSMaxRange(lines) {
            let line = text.paragraphRange(for: NSRange(location: location, length: 0))
            var attributes = hidden
            if let start = nextRow, start >= line.location, start < NSMaxRange(line) {
                let isFirst = row == 0
                let isLast = row == content.rowLines.count - 1
                let top = isFirst ? above : 0
                let before = top + grid.blockHeight(row)
                if isLast {
                    let paragraph = theme.collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
                    paragraph.paragraphSpacingBefore = before
                    paragraph.paragraphSpacing = below
                    attributes[.paragraphStyle] = paragraph
                } else if let known = styles[before] {
                    attributes[.paragraphStyle] = known
                } else {
                    let paragraph = theme.collapsedParagraph.mutableCopy() as! NSMutableParagraphStyle
                    paragraph.paragraphSpacingBefore = before
                    styles[before] = paragraph
                    attributes[.paragraphStyle] = paragraph
                }
                attributes[.anclaBlock] = TableRowDecoration(table: grid, row: row, top: top, indent: indent)
                row += 1
                nextRow = rows.next()
            } else {
                attributes[.paragraphStyle] = theme.collapsedParagraph
            }
            storage.setAttributes(attributes, range: line)
            location = NSMaxRange(line)
        }
        for link in links { storage.addAttribute(.anclaLink, value: link.index, range: link.range) }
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
        case .math, .thematicBreak, .image, .taskBox, .listItem, .tableRow:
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
