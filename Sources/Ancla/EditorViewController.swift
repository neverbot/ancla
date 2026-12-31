import AnclaCore
import AnclaDiagrams
import AnclaEditor
import AnclaGit
import AppKit

/// The page of a note window: the text in a centred column that scrolls under the transparent title bar, the save
/// indicator, and the notice shown in place of the text when the note cannot be edited. Styles the text live from a
/// background parse. The source view shows the same text, unstyled, with line numbers.
@MainActor
final class EditorViewController: NSViewController, NSTextStorageDelegate, NSTextViewDelegate {
    static let columnCharacters: CGFloat = 72
    static let minimumMargin: CGFloat = 48
    static let topInset: CGFloat = 56
    static let bottomSpace: CGFloat = 120
    /// Height of a title bar without a toolbar. The window's title bar is taller, and the first line keeps the
    /// place it would have below the shorter one.
    static let compactTitlebarHeight: CGFloat = 28
    /// Distance from the indicator's dot to the right and bottom edges of the page.
    static let indicatorRight: CGFloat = 16
    static let indicatorBottom: CGFloat = 12

    let session: NoteSession
    let textView: EditorTextView
    let indicator = SaveIndicatorView()
    private let scrollView = NSScrollView()
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")
    /// What happened to the file on disk, under the title bar.
    let noticeBar = NoticeBar()
    private var appliedColumn: (width: CGFloat, inset: CGFloat, top: CGFloat)?
    private var appliedTopInset: CGFloat?

    // MARK: Rendering state

    private let renderer = BackgroundRenderer()
    let applier: StyleApplier
    /// Links are checked against it; set when the folder's index is rebuilt. A new index restyles only the links whose
    /// check changed and the images whose file it finds or no longer finds: styling the whole note outside an edit
    /// would drop the layout of every line above the page, and the page would show other lines.
    var index: RepositoryIndex? {
        didSet { requestRendering() }
    }
    /// Grows with every change of the characters.
    private(set) var version = 0
    /// Characters changed since the applied rendering, in the current text.
    private var pendingEdits: UTF16Range?
    /// The lines that were revealed when the applied attributes were set, in the current text.
    private var appliedRevealed: [UTF16Range] = []
    /// The next rendering restyles the whole text.
    private var needsFullApply = true
    /// The page as a note opens: rendered whole, with the caret parked at the start of the body, until the user
    /// first clicks, types or places the caret.
    private(set) var rest = PageRest.ended
    /// Called after each rendering is applied, with its version (perf probe and snapshots).
    var onApply: ((Int) -> Void)?
    /// Images decoded while a rendering was pending: the next rendering restyles their lines.
    private var loadedImagePaths: Set<String> = []
    /// The page's diagrams, laid out off the main thread.
    let diagrams = DiagramCache()
    /// Sources of diagrams laid out while a rendering was pending: the next rendering restyles their blocks.
    private var renderedDiagramSources: Set<String> = []

    // MARK: Source view

    /// Styled or source; every page opens styled.
    private(set) var mode = PageMode.initial
    /// The line numbers, shown in the source view.
    let gutter: LineNumberGutter
    /// The characters carry the source style and the line numbers show. Set apart from `mode` while the page
    /// goes back to styled: the source style stays until the styled rendering is applied.
    private(set) var showsSource = false
    /// The first character at the top of the page when the page left the source view: put back there once the
    /// styles are applied. Moves with the edits made in between.
    private var pendingTopLine: Int?
    /// The muted ranges on the text, from the last rendering applied in the source view.
    private var appliedMarks: [UTF16Range] = []
    private var appliedMarksLength = 0
    /// The next rendering colours the markers of the whole text.
    private var marksNeedFullApply = true
    /// The number of digits of the last line number, which the left margin makes room for.
    private var gutterDigits = 1

    init(session: NoteSession, theme: ThemeAttributes, index: RepositoryIndex?, images: ImageCache?) {
        self.session = session
        self.index = index
        applier = StyleApplier(theme: theme)
        applier.images = images
        applier.diagrams = diagrams
        textView = TextKitSetup.makeTextView(columnWidth: 600, theme: theme)
        gutter = LineNumberGutter(textView: textView)
        super.init(nibName: nil, bundle: nil)
        gutter.isHidden = true
        textView.addSubview(gutter)
        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.taskBoxAt = { [weak self] index in self?.taskBox(at: index) }
        textView.onMarkedTextEnded = { [weak self] in self?.markedTextEnded() }
        textView.revealTableAt = { [weak self] point in self?.revealTable(at: point) }
        textView.onMouseSelection = { [weak self] began in self?.mouseSelection(began: began) }
        textView.onWillDraw = { [weak self] in self?.editingFramesFollowEdit() }
        session.onNoticeBarChange = { [weak self] in self?.showNoticeBar() }
        textView.linkAt = { [weak self] point in self?.link(at: point) }
        textView.followLink = { [weak self] hit, command in self?.follow(hit, newWindow: command) }
        textView.onHover = { [weak self] point, modifiers in self?.hover(at: point, modifiers: modifiers) }
        textView.onKeyDown = { [weak self] in
            self?.lastKeyDown = .now
            self?.endPassingNotice()
            self?.endRest(reveal: true)
            self?.hideHoverLabel()
            self?.onKeyDown?()
        }
        if let images {
            NotificationCenter.default.addObserver(
                self, selector: #selector(imageDidLoad(_:)), name: ImageCache.didLoad, object: images)
        }
        diagrams.priority = { [weak self] source in self?.diagramDistance(source) ?? 0 }
        NotificationCenter.default.addObserver(
            self, selector: #selector(diagramDidRender(_:)), name: DiagramCache.didRender, object: diagrams)
    }

    /// Styles again the blocks of the diagram just laid out.
    @objc private func diagramDidRender(_ notification: Notification) {
        guard mode == .styled, let source = notification.userInfo?[DiagramCache.sourceKey] as? String else { return }
        guard let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length, !textView.hasMarkedText()
        else {
            renderedDiagramSources.insert(source)
            return
        }
        let ranges = StyleApplier.diagramRanges(in: rendering, text: storage.string as NSString) { $0 == source }
        guard !ranges.isEmpty else { return }
        restyleKeepingFirstVisibleLine(rendering, ranges: ranges, storage: storage)
    }

    /// How far, in characters, the nearest diagram block with `source` sits from the top of the page: the diagram
    /// laid out first is the nearest.
    private func diagramDistance(_ source: String) -> Int {
        guard let rendering = applier.rendering, rendering.version == version else { return Int.max }
        let text = textView.string as NSString
        let top = firstVisibleCharacter() ?? 0
        var nearest = Int.max
        for diagram in rendering.plan.diagrams where diagram.source.end <= text.length {
            guard text.substring(with: diagram.source.nsRange) == source else { continue }
            let distance = diagram.range.end < top ? top - diagram.range.end : max(0, diagram.range.location - top)
            nearest = min(nearest, distance)
        }
        return nearest
    }

    /// Styles again the lines of the images read from the path just decoded.
    @objc private func imageDidLoad(_ notification: Notification) {
        guard mode == .styled, let path = notification.userInfo?[ImageCache.pathKey] as? String else { return }
        guard let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length, !textView.hasMarkedText()
        else {
            loadedImagePaths.insert(path)
            return
        }
        let ranges = StyleApplier.imageRanges(in: rendering) { $0 == path }
        guard !ranges.isEmpty else { return }
        restyleKeepingFirstVisibleLine(rendering, ranges: ranges, storage: storage)
    }

    /// Styles `ranges` again, outside an edit, so that the line at the top of the page stays where it is: an image
    /// that loads or changes size above it would otherwise push the text the user is reading.
    private func restyleKeepingFirstVisibleLine(
        _ rendering: EditorRendering, ranges: [UTF16Range], storage: NSTextStorage
    ) {
        keepingLineInPlace {
            applier.apply(rendering, revealed: RevealedLines(currentRevealedLines()), ranges: ranges, to: storage)
            return nil
        }
        updateEditingFrame()
    }

    /// Runs `restyle`, which styles text outside an edit, and scrolls so that a line stays where it was on the page:
    /// the line holding the character at `caret` while it is on the page, else the first line at least partly
    /// below the top of the page. Blocks that change height above that line (a table going from its rows to its
    /// grid, fences that show or hide) then move what is above it, never the line itself.
    /// `restyle` may return the characters it changed; nothing is scrolled when they all sit below the kept line,
    /// and the lines from the first of them to the kept line are laid out again, else every line from the start.
    /// With `clicked`, a caret put in a row of a grid by a click keeps the line of the cell under the pointer in
    /// place, else the top of its row.
    private func keepingLineInPlace(at caret: Int? = nil, clicked: Bool = false, _ restyle: () -> NSRange?) {
        let anchor = caret.flatMap { visibleLine(at: $0, clicked: clicked) } ?? firstVisibleLine()
        let changed = restyle()
        guard let anchor, let layout = textView.textLayoutManager, let content = layout.textContentManager else {
            relayOutViewport()
            return
        }
        let documentStart = layout.documentRange.location
        if let changed, changed.location >= anchor.unaffectedFrom {
            relayOutViewport()
            return
        }
        // Lines above the anchor are laid out so its new place is exact.
        let from = changed.flatMap { content.location(documentStart, offsetBy: min($0.location, anchor.offset)) }
        layout.ensureLayout(for: NSTextRange(location: from ?? documentStart, end: anchor.end) ?? layout.documentRange)
        if let top = lineTop(at: anchor.offset, measure: anchor.measure), top != anchor.top {
            let clip = scrollView.contentView
            let y = max(clip.bounds.minY + top - anchor.top, -scrollView.contentInsets.top)
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
            scrollView.reflectScrolledClipView(clip)
        }
        relayOutViewport()
    }

    /// A line kept in place by `keepingLineInPlace`: the character it holds, the end of its paragraph, where it is
    /// in the text container, how that place is measured, and the offset from which changes cannot move it.
    private struct KeptLine {
        let offset: Int
        let end: NSTextLocation
        let top: CGFloat
        let measure: LineMeasure
        let unaffectedFrom: Int
    }

    /// What the place of a kept line is.
    private enum LineMeasure {
        /// The top of its paragraph.
        case paragraph
        /// The top of the line of text holding the character, or of its row of a grid.
        case lineTop
        /// The middle of the line of text holding the character, or of the line of the grid's cell that shows it.
        /// A row of a grid is taller than its line of markdown, and a click lands anywhere in it: the markdown line
        /// takes the place of the cell's line under the pointer.
        case lineMiddle
    }

    /// The line holding the character at `offset`, when it is laid out and at least partly on the page. A line
    /// that takes no height (a hidden fence the caret just reached) gives the nearest line above it that does, so
    /// the text the user was looking at stays while the hidden line opens below it. With `clicked`, a row of a
    /// grid is measured by the line of the cell holding the character.
    private func visibleLine(at offset: Int, clicked: Bool = false, tries: Int = 8) -> KeptLine? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              offset <= (textView.string as NSString).length,
              let location = content.location(content.documentRange.location, offsetBy: offset),
              let fragment = layout.textLayoutFragment(for: location), fragment.layoutFragmentFrame != .zero
        else { return nil }
        if fragment.layoutFragmentFrame.height < 1 {
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            return start > 0 && tries > 0 ? visibleLine(at: start - 1, clicked: clicked, tries: tries - 1) : nil
        }
        let inGrid = (fragment as? BlockLayoutFragment)?.tableRowTop != nil
        let measure: LineMeasure = clicked && inGrid ? .lineMiddle : .lineTop
        guard let top = lineTop(at: offset, measure: measure) else { return nil }
        let clip = scrollView.contentView.bounds
        let origin = textView.textContainerOrigin.y
        let pageTop = clip.minY + scrollView.contentInsets.top - origin
        let pageBottom = clip.maxY - scrollView.contentInsets.bottom - origin
        guard top < pageBottom, fragment.layoutFragmentFrame.maxY > pageTop else { return nil }
        let end = fragment.rangeInElement.endLocation
        let unaffected = content.offset(from: content.documentRange.location, to: end)
        return KeptLine(offset: offset, end: end, top: top, measure: measure, unaffectedFrom: unaffected)
    }

    /// The first line at least partly below the top of the page, with its paragraph's top in the text container;
    /// nil when the page is scrolled to the top, where nothing above can push it.
    private func firstVisibleLine() -> KeptLine? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return nil }
        let clip = scrollView.contentView.bounds
        let pageTop = clip.minY + scrollView.contentInsets.top
        guard pageTop > 0 else { return nil }
        let point = CGPoint(x: 0, y: pageTop - textView.textContainerOrigin.y)
        guard let fragment = layout.textLayoutFragment(for: point) else { return nil }
        let offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        return KeptLine(
            offset: offset, end: fragment.rangeInElement.endLocation, top: fragment.layoutFragmentFrame.minY,
            measure: .paragraph, unaffectedFrom: offset)
    }

    /// Where, in the text container, `measure` places the paragraph or line holding the character at `offset`.
    private func lineTop(at offset: Int, measure: LineMeasure) -> CGFloat? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: offset),
              let fragment = layout.textLayoutFragment(for: location)
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        if measure == .paragraph { return frame.minY }
        let inParagraph = offset - content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        if let grid = fragment as? BlockLayoutFragment, let row = grid.tableRowTop {
            guard measure == .lineMiddle, let middle = grid.tableLineMiddle(caret: inParagraph) else { return frame.minY + row }
            return frame.minY + middle
        }
        let lines = fragment.textLineFragments
        let line = lines.first { inParagraph < NSMaxRange($0.characterRange) } ?? lines.last
        let bounds = line?.typographicBounds ?? .zero
        return frame.minY + (measure == .lineMiddle ? bounds.midY : bounds.minY)
    }

    /// Lays out the visible fragments again at once. An attribute change made outside an edit (an image that
    /// finished decoding) moves the lines below it, and the visible fragments otherwise keep their old places until
    /// the next edit or scroll. A jump to a place far down the note lays out lines for the first time.
    private func relayOutViewport() {
        textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
        // The views that draw the lines take their height from the laid-out text in the text view's layout pass,
        // which nothing else asks for here: lines below the old height would stay clipped.
        textView.needsLayout = true
    }

    /// Styles every image line again, after the column width or the screen's resolution changed, and every table and
    /// formula block with the column width.
    /// Returns false when the applied rendering is out of date, and nothing was restyled.
    @discardableResult
    private func restyleImages(tables: Bool = false) -> Bool {
        guard mode == .styled, let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length, !textView.hasMarkedText()
        else { return false }
        let ranges = StyleApplier.imageRanges(in: rendering)
            + (tables ? StyleApplier.tableRanges(in: rendering) + StyleApplier.mathBlockRanges(in: rendering)
                + StyleApplier.diagramRanges(in: rendering, text: storage.string as NSString) : [])
        guard !ranges.isEmpty else { return true }
        restyleKeepingFirstVisibleLine(rendering, ranges: ranges, storage: storage)
        return true
    }

    /// A rendering that arrived while marked text was on the page waits for it to end: styling the text would wipe
    /// the marked-text highlight of a dead key or an input method.
    private var renderingWaitsForMarkedText = false

    private func markedTextEnded() {
        guard renderingWaitsForMarkedText else { return }
        renderingWaitsForMarkedText = false
        requestRendering()
    }

    /// The task box whose characters hold or border `index`, while it is drawn as a box in the applied rendering.
    func taskBox(at index: Int) -> NSRange? {
        guard mode == .styled, let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length
        else { return nil }
        let revealed = RevealedLines(currentRevealedLines())
        for run in rendering.plan.runs {
            guard case .taskBox = run.role, run.range.location <= index, index <= run.range.end else { continue }
            let drawn = rendering.plan.markers.contains {
                $0.kind == .task && $0.range == run.range
                    && MarkerVisibility.visibility(of: $0, revealed: revealed) == .replaced
            }
            if drawn { return run.range.nsRange }
        }
        return nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        let view = NSView()

        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.documentView = textView
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)

        noticeLabel.font = .systemFont(ofSize: 13)
        noticeLabel.alignment = .center
        noticeLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(noticeLabel)

        indicator.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(indicator)

        noticeBar.isHidden = true
        noticeBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(noticeBar)

        hoverLabel.isHidden = true
        view.addSubview(hoverLabel)
        linkPreview.isHidden = true
        linkPreview.onClick = { [weak self] modifiers in self?.previewClicked(modifiers) }
        linkPreview.onExit = { [weak self] in self?.pointerLeftPreview() }
        linkPreview.onScroll = { [weak self] event in
            self?.hideHoverLabel()
            self?.scrollView.scrollWheel(with: event)
        }
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidResignKey(_:)), name: NSWindow.didResignKeyNotification, object: nil)
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(clipViewDidScroll(_:)), name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView)
        NotificationCenter.default.addObserver(
            self, selector: #selector(windowDidEndLiveResize(_:)), name: NSWindow.didEndLiveResizeNotification,
            object: nil)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            // The dot's edge 16 points from the right and 12 from the bottom; the view reaches past it to take
            // clicks, and grows leftwards.
            indicator.trailingAnchor.constraint(
                equalTo: view.trailingAnchor, constant: SaveIndicatorView.padding - Self.indicatorRight),
            indicator.bottomAnchor.constraint(
                equalTo: view.bottomAnchor, constant: SaveIndicatorView.padding - Self.indicatorBottom),
            noticeLabel.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            noticeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            noticeLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            noticeBar.topAnchor.constraint(equalTo: view.topAnchor),
            noticeBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: NoticeBar.height),
            noticeBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            noticeBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        self.view = view
        showTheme()
        showSession()
    }

    /// Puts the session's text and notice on the page. A note other than the one shown before (`newNote`) always
    /// opens styled.
    func showSession(newNote: Bool = false) {
        if newNote, mode != .styled || showsSource { closeSourceForNewNote() }
        textView.session = session
        hideHoverLabel()
        previewed = nil
        heldCommand.reset()
        stopHeldCommandTimer()
        showsCaret(true)
        applier.reset()
        textView.setEditingFrames([])
        needsFullApply = true
        pendingEdits = nil
        appliedRevealed = []
        textView.string = session.text
        if let storage = textView.textStorage, storage.length > 0 {
            storage.setAttributes(pageAttributes, range: NSRange(location: 0, length: storage.length))
        }
        textView.isEditable = !session.isReadOnly
        textView.isSelectable = session.notice?.hidesText != true
        // A target left for the note shown before does not apply to this text.
        pendingScroll = nil
        rest = PageRest(opening: session.text)
        textView.setSelectedRange(NSRange(location: rest.caret, length: 0))
        // Undo never reaches back into the note shown before.
        textView.undoManager?.removeAllActions()
        scrollView.isHidden = session.notice?.hidesText == true
        let pageNotice = session.notice.flatMap { $0.hidesText ? $0 : nil }
        noticeLabel.stringValue = pageNotice?.text ?? ""
        noticeLabel.isHidden = pageNotice == nil
        onIndicatorChange?()
        showNoticeBar()
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: -scrollView.contentInsets.top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    // MARK: - Notice bar and changes on disk

    /// Called when the user asks to convert a note in another encoding to UTF-8.
    var onConvertToUTF8: (() -> Void)?
    /// Called when the user keeps one side of the note's conflict.
    var onKeepSide: ((ConflictSide) -> Void)?

    /// Shows the session's notice about the file on disk, else the one about a conflict, else the one about a note
    /// in another encoding, or hides the bar; and makes the text read-only while the note cannot be saved.
    func showNoticeBar() {
        textView.isEditable = !session.isReadOnly
        let wasHidden = noticeBar.isHidden
        if let notice = session.diskNotice {
            var actions: [NoticeBar.Action] = []
            if case .changedOnDisk(let bytes) = notice {
                actions.append(NoticeBar.Action(title: String(localized: "Keep My Text")) { [weak self] in
                    self?.session.keepText()
                })
                // Bytes that are not UTF-8 would be shown read-only, out of reach of Undo; bytes that could not be
                // read cannot be shown at all.
                if let bytes, NoteFile(onDisk: bytes).problem == nil {
                    actions.append(NoticeBar.Action(title: String(localized: "Use the File on Disk")) { [weak self] in
                        self?.useFileOnDisk(bytes)
                    })
                }
            }
            noticeBar.show(notice.text, actions: actions)
        } else if let conflict = session.conflict {
            let mine = NoticeBar.Action(title: String(localized: "Keep Mine")) { [weak self] in self?.onKeepSide?(.mine) }
            let theirs = NoticeBar.Action(title: String(localized: "Keep Theirs")) { [weak self] in self?.onKeepSide?(.theirs) }
            noticeBar.show(
                conflict.text, detail: NoteSession.ConflictNotice.detail, actions: conflict.canKeepSide ? [mine, theirs] : [])
        } else if case .otherEncoding(let encoding) = session.notice {
            let convert = NoticeBar.Action(title: String(localized: "Convert to UTF-8")) { [weak self] in
                self?.onConvertToUTF8?()
            }
            noticeBar.show(session.notice?.text ?? "", detail: Localized.encodingName(encoding), actions: [convert])
        } else if let passing = passingNotice {
            let dismiss = NoticeBar.Action(title: String(localized: "OK")) { [weak self] in self?.endPassingNotice() }
            noticeBar.show(passing, actions: [dismiss])
        } else {
            noticeBar.isHidden = true
        }
        if isViewLoaded, wasHidden != noticeBar.isHidden { view.needsLayout = true }
    }

    // MARK: - Passing notices

    /// A sentence about something the user just did, shown in the notice bar while no notice about the note
    /// shows, until OK, the next key or `passingNoticeDuration`.
    private(set) var passingNotice: String?
    private var passingNoticeTask: Task<Void, Never>?
    static let passingNoticeDuration: Duration = .seconds(8)

    func showPassingNotice(_ text: String) {
        passingNotice = text
        showNoticeBar()
        passingNoticeTask?.cancel()
        // Snapshots look at the bar after the run that showed it.
        guard !SnapshotMode.isActive else { return }
        passingNoticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.passingNoticeDuration)
            guard !Task.isCancelled else { return }
            self?.endPassingNotice()
        }
    }

    func endPassingNotice() {
        guard passingNotice != nil else { return }
        passingNotice = nil
        passingNoticeTask?.cancel()
        passingNoticeTask = nil
        showNoticeBar()
    }

    /// Shows the session's text again after the file changed on disk while the note had no unsaved edits. The
    /// selection follows its text through the change, and the line at the caret (the first line on the page when
    /// the caret is off it) stays where it was on the page; Undo starts afresh, since the old edits no longer apply.
    func reloadKeepingPlace(previousNotice: NoteSession.Notice?, clearingUndo: Bool = true) {
        guard previousNotice == nil, session.notice == nil, let storage = textView.textStorage else {
            let location = currentLocation()
            let wasResting = rest.isResting
            let selection = textView.selectedRange()
            let kept = previousNotice?.hidesText == true ? nil : keptPlace()
            let old = NSString(string: textView.string)
            showSession()
            renderAll()
            guard !wasResting else { return }
            guard session.notice?.hidesText != true, let kept else {
                scroll(to: .location(location))
                return
            }
            let change = TextChange(from: old, to: textView.string as NSString)
            select(Self.mapped(selection, through: change))
            putBack(kept, through: change)
            return
        }
        hideHoverLabel()
        if textView.hasMarkedText() { textView.unmarkText() }
        let selection = textView.selectedRange()
        let origin = scrollView.contentView.bounds.origin
        let kept = keptPlace()
        let change = TextChange(from: NSString(string: storage.string), to: session.text as NSString)
        // Edited in the storage directly: no Undo entry, and the note stays unedited.
        storage.replaceCharacters(
            in: NSRange(location: 0, length: storage.length),
            with: NSAttributedString(string: session.text, attributes: pageAttributes))
        if clearingUndo { textView.undoManager?.removeAllActions() }
        restore(selection: Self.mapped(selection, through: change), origin: origin)
        if let kept { putBack(kept, through: change) }
        renderAll()
    }

    /// `selection`, in a text replaced by `change`, in the new text.
    private static func mapped(_ selection: NSRange, through change: TextChange) -> NSRange {
        let start = change.map(selection.location)
        let end = max(change.map(NSMaxRange(selection)), start)
        return NSRange(location: start, length: end - start)
    }

    /// Puts the line of `kept`, in a text just replaced by `change`, back where it was on the page. The whole text was
    /// laid out again from estimated heights: the line goes back now, and again once the styles, which change
    /// heights, are applied.
    private func putBack(_ kept: PagePlace, through change: TextChange) {
        let moved = PagePlace(offset: change.map(kept.offset), measure: kept.measure, pageY: kept.pageY)
        place(moved)
        pendingPlace = moved
    }

    /// A line and where it is on the page: its top, as `measure` places it, `pageY` points below the top of the
    /// visible part of the text view.
    private struct PagePlace {
        let offset: Int
        let measure: LineMeasure
        let pageY: CGFloat
    }

    /// A line put back in place after the text was replaced, to put back again once its rendering is applied.
    private var pendingPlace: PagePlace?

    /// The line holding the caret while it is on the page, else the first line on the page, and where it is.
    private func keptPlace() -> PagePlace? {
        guard let line = visibleLine(at: textView.selectedRange().location) ?? firstVisibleLine() else { return nil }
        let pageY = line.top + textView.textContainerOrigin.y - scrollView.contentView.bounds.minY
        return PagePlace(offset: line.offset, measure: line.measure, pageY: pageY)
    }

    /// Scrolls so the line of `place` is `place.pageY` points below the top of the visible part of the text view,
    /// laying out every line above it first so the place is exact.
    private func place(_ place: PagePlace) {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        let start = content.documentRange.location
        let offset = min(place.offset, (textView.string as NSString).length)
        guard let location = content.location(start, offsetBy: offset) else { return }
        let paragraph = layout.textLayoutFragment(for: location)?.rangeInElement.endLocation ?? location
        layout.ensureLayout(for: NSTextRange(location: start, end: paragraph) ?? NSTextRange(location: start))
        guard let top = lineTop(at: offset, measure: place.measure) else { return }
        let clip = scrollView.contentView
        let y = max(top + textView.textContainerOrigin.y - place.pageY, -scrollView.contentInsets.top)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scrollView.reflectScrolledClipView(clip)
        relayOutViewport()
    }

    /// Replaces the text with the file's bytes as one undoable edit, so Undo brings the typed text back.
    private func useFileOnDisk(_ bytes: Data) {
        replaceText(with: bytes, actionName: String(localized: "Use the File on Disk"))
    }

    /// Replaces the text with `bytes`, just written to the note's file, as one undoable edit named `actionName`:
    /// Undo brings the earlier text back. The selection follows its text through the change, and the line at the
    /// caret (the first line on the page when the caret is off it) stays where it was on the page.
    func replaceText(with bytes: Data, actionName: String) {
        guard let storage = textView.textStorage else { return }
        if textView.hasMarkedText() { textView.unmarkText() }
        hideHoverLabel()
        let text = String(decoding: bytes, as: UTF8.self)
        let selection = textView.selectedRange()
        let origin = scrollView.contentView.bounds.origin
        let kept = keptPlace()
        let change = TextChange(from: NSString(string: storage.string), to: text as NSString)
        let all = NSRange(location: 0, length: storage.length)
        textView.breakUndoCoalescing()
        guard textView.shouldChangeText(in: all, replacementString: text) else { return }
        storage.replaceCharacters(in: all, with: NSAttributedString(string: text, attributes: pageAttributes))
        textView.didChangeText()
        textView.breakUndoCoalescing()
        textView.undoManager?.setActionName(actionName)
        session.adopt(bytes)
        restore(selection: Self.mapped(selection, through: change), origin: origin)
        if let kept { putBack(kept, through: change) }
        renderAll()
    }

    private func restore(selection: NSRange, origin: NSPoint) {
        let length = (textView.string as NSString).length
        let location = min(selection.location, length)
        textView.setSelectedRange(NSRange(location: location, length: min(selection.length, length - location)))
        let clip = scrollView.contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Changes the theme, variant, scale or contrast, and restyles the whole note with the applied rendering, or
    /// asks for one when it is out of date.
    func setTheme(_ theme: ThemeAttributes) {
        applier.theme = theme
        showTheme()
        appliedColumn = nil
        view.needsLayout = true
        needsFullApply = true
        if showsSource, mode == .source {
            applySourceAttributes()
        } else if let rendering = applier.rendering, rendering.version == version {
            apply(rendering)
        } else {
            requestRendering()
        }
    }

    private func showTheme() {
        let theme = applier.theme
        // Scrollers and the find bar follow the paper.
        view.appearance = NSAppearance(named: theme.variant == .night ? .darkAqua : .aqua)
        scrollView.backgroundColor = theme.paper
        textView.backgroundColor = theme.paper
        showsCaret(previewed == nil)
        textView.typingAttributes = pageAttributes
        gutter.setTextAttributes(theme.source)
        gutter.color = theme.muted
        gutter.gap = theme.em
        gutter.refresh()
        noticeLabel.textColor = theme.muted
        noticeBar.setColors(text: theme.ink, background: theme.code, rule: theme.rule)
        indicator.color = theme.muted
        indicator.amber = theme.amber
        onThemeChange?(theme)
    }

    /// Called when the indicator may show something else: another note is on the page.
    var onIndicatorChange: (() -> Void)?

    /// Called when the page shows a theme, at first and after each change.
    var onThemeChange: ((ThemeAttributes) -> Void)? {
        didSet { onThemeChange?(applier.theme) }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutColumn()
    }

    /// Centres a column of at most 72 digit widths, with at least 48 points on each side. Applied only when it
    /// changes: a new inset lays out the whole note again.
    private func layoutColumn() {
        let top = view.safeAreaInsets.top + (noticeBar.isHidden ? 0 : NoticeBar.height)
        if appliedTopInset != top {
            appliedTopInset = top
            scrollView.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: Self.bottomSpace, right: 0)
        }
        let width = scrollView.contentSize.width
        // The text view is exactly as wide as the visible page, so the page never scrolls sideways. Its width
        // follows the page through its autoresizing mask, which loses the difference when the page starts at no
        // width.
        if textView.frame.width != width { textView.setFrameSize(NSSize(width: width, height: textView.frame.height)) }
        if scrollView.contentView.bounds.minX != 0 {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollView.contentView.bounds.minY))
        }
        let font = showsSource ? applier.theme.sourceFont : applier.theme.bodyFont
        let digit = ("0" as NSString).size(withAttributes: [.font: font]).width
        var column = max(80, min((Self.columnCharacters * digit).rounded(), width - 2 * Self.minimumMargin))
        var inset = max(0, ((width - column) / 2).rounded(.down))
        if showsSource {
            // The margin holds the widest line number and its gap.
            let needed = (CGFloat(gutterDigits) * digit + 1.5 * gutter.gap).rounded(.up)
            if inset < needed {
                inset = needed
                column = max(80, min(column, width - needed - Self.minimumMargin))
            }
        }
        let scale = view.window?.backingScaleFactor ?? 2
        if applier.pixelScale != scale {
            applier.pixelScale = scale
            restyleImages()
        }
        let lift = noticeBar.isHidden ? max(0, view.safeAreaInsets.top - Self.compactTitlebarHeight) : 0
        let textTop = max(0, Self.topInset - lift)
        let gutterFrame = NSRect(x: 0, y: 0, width: inset, height: textView.bounds.height)
        if gutter.frame != gutterFrame { gutter.frame = gutterFrame }
        if let appliedColumn, appliedColumn.width == column, appliedColumn.inset == inset, appliedColumn.top == textTop {
            return
        }
        let anchor = columnAnchor ?? firstVisibleCharacter()
        appliedColumn = (column, inset, textTop)
        textView.textContainerInset = NSSize(width: inset, height: textTop)
        textView.textContainer?.size = NSSize(width: column, height: CGFloat.greatestFiniteMagnitude)
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let textWidth = max(1, column - 2 * padding)
        if applier.columnWidth != textWidth {
            applier.columnWidth = textWidth
            imagesNeedRestyle = true
        }
        columnAnchor = anchor
        // During a live resize the column changes at every step: images are styled again, and the top line put
        // back, once it ends.
        if !view.inLiveResize { finishColumnChange() }
    }

    /// The first character visible under the title bar before the column started changing; nil at the top.
    private var columnAnchor: Int?
    /// The column width changed since images and tables were last styled for it.
    private var imagesNeedRestyle = false

    /// Restyles images and tables for the new column and scrolls the line that was at the top back there.
    private func finishColumnChange() {
        if imagesNeedRestyle, restyleImages(tables: true) { imagesNeedRestyle = false }
        if let anchor = columnAnchor {
            columnAnchor = nil
            scrollLine(at: min(anchor, (textView.string as NSString).length), below: 0)
        } else {
            relayOutViewport()
        }
        gutter.refresh()
        updateEditingFrame()
    }

    /// The first character at least partly visible under the title bar; nil when the page is at its top.
    func firstVisibleCharacter() -> Int? {
        let clip = scrollView.contentView.bounds
        let pageTop = clip.minY + scrollView.contentInsets.top
        guard pageTop > textView.textContainerOrigin.y else { return nil }
        return textView.characterIndexForInsertion(at: NSPoint(x: textView.textContainerOrigin.x + 1, y: pageTop + 1))
    }

    @objc private func windowDidEndLiveResize(_ notification: Notification) {
        guard notification.object as? NSWindow === view.window else { return }
        finishColumnChange()
    }

    /// A drag that resized the page inside the window ended: images, tables and the top line are set again for the
    /// new column, as at the end of a window's live resize, which such a drag does not send.
    func pageResizeDidEnd() {
        finishColumnChange()
    }

    // MARK: - Source view

    /// What the characters of the page start with: the body style, or the source style.
    private var pageAttributes: [NSAttributedString.Key: Any] {
        showsSource ? applier.theme.source : applier.theme.base
    }

    /// Shows the note styled or as source, on the same text storage: the characters, the selection, Undo and the
    /// edited state stay as they are, and the character at the top of the page stays there.
    func setMode(_ newMode: PageMode) {
        guard newMode != mode, textView.textStorage != nil else { return }
        if textView.hasMarkedText() { textView.unmarkText() }
        hideHoverLabel()
        // Typing before and after the switch are separate Undo steps.
        textView.breakUndoCoalescing()
        let anchor = firstVisibleCharacter()
        mode = newMode
        if mode == .source {
            pendingTopLine = nil
            showSource(keepingTopLine: anchor)
        } else {
            // The source style stays until the styled rendering is applied, which then leaves the source view.
            let current = applier.rendering
            applier.reset()
            needsFullApply = true
            pendingEdits = nil
            appliedRevealed = []
            pendingTopLine = anchor
            if let current, current.version == version {
                apply(current)
            } else {
                requestRendering()
            }
        }
    }

    private func showSource(keepingTopLine anchor: Int?) {
        guard let storage = textView.textStorage else { return }
        showsSource = true
        textView.setEditingFrames([])
        gutter.lineStarts = LineStarts(storage.mutableString)
        gutterDigits = String(gutter.lineStarts.count).count
        gutter.isHidden = false
        applySourceAttributes()
        textView.typingAttributes = applier.theme.source
        relayoutColumn(keepingTopLine: anchor)
    }

    /// Leaves the source view at once, before another note's text replaces this one: nothing of it is kept.
    private func closeSourceForNewNote() {
        mode = .styled
        showsSource = false
        gutter.isHidden = true
        appliedMarks = []
        pendingTopLine = nil
        columnAnchor = nil
        appliedColumn = nil
        if isViewLoaded { view.needsLayout = true }
    }

    /// Called once the styled rendering is on the text after the source view.
    private func leaveSource() {
        showsSource = false
        gutter.isHidden = true
        appliedMarks = []
        let anchor = pendingTopLine
        pendingTopLine = nil
        relayoutColumn(keepingTopLine: anchor)
    }

    /// Measures the column again in the page's font, and puts `anchor` back at the top of the page.
    private func relayoutColumn(keepingTopLine anchor: Int?) {
        columnAnchor = anchor
        appliedColumn = nil
        guard isViewLoaded else { return }
        layoutColumn()
        // The first scroll after the change of fonts and column places the lines above from estimated heights; the
        // second lands where they are laid out.
        if let anchor { scrollLine(at: min(anchor, (textView.string as NSString).length), below: 0) }
    }

    /// Sets the source style on every character, and the marker colour from the applied rendering when it matches
    /// the text, in one editing pass that changes no character.
    private func applySourceAttributes() {
        guard let storage = textView.textStorage else { return }
        marksNeedFullApply = true
        guard storage.length > 0 else { return }
        storage.beginEditing()
        storage.setAttributes(applier.theme.source, range: NSRange(location: 0, length: storage.length))
        if let rendering = applier.rendering, rendering.version == version, rendering.utf16Length == storage.length {
            colourMarks(rendering, in: storage)
        }
        storage.endEditing()
        relayOutViewport()
        gutter.refresh()
    }

    /// Colours the markers of `rendering` in Muted and the rest in Ink, over the paragraphs that changed since the
    /// last rendering coloured: the edited characters and the markers that differ. Only colours change, so no line
    /// changes height.
    private func colourMarks(_ rendering: EditorRendering, in storage: NSTextStorage) {
        let text = storage.mutableString
        // Listed by the background render while the source view shows; listed here once when it opens.
        let marks = rendering.sourceMarks ?? SourceMarkers.ranges(in: rendering.plan, text: text)
        var ranges: [UTF16Range] = []
        if marksNeedFullApply {
            ranges = [UTF16Range(location: 0, length: storage.length)]
        } else {
            if let edits = pendingEdits { ranges.append(edits) }
            if let changed = RenderingDiff.changedRange(
                old: appliedMarks, new: marks, oldLength: appliedMarksLength, newLength: storage.length) {
                ranges.append(changed)
            }
        }
        let paragraphs = ParagraphRanges.covering(ranges, in: text)
        if !paragraphs.isEmpty {
            let ink = applier.theme.ink
            let muted = applier.theme.muted
            storage.beginEditing()
            for paragraph in paragraphs {
                storage.addAttribute(.foregroundColor, value: ink, range: paragraph)
                for mark in SourceMarkers.ranges(marks, within: UTF16Range(paragraph)) {
                    if let part = StyleApplier.clip(mark, to: paragraph) {
                        storage.addAttribute(.foregroundColor, value: muted, range: part)
                    }
                }
            }
            storage.endEditing()
        }
        appliedMarks = marks
        appliedMarksLength = storage.length
        marksNeedFullApply = false
    }

    // MARK: - Rendering

    /// Renders the current text again and restyles all of it.
    func renderAll() {
        needsFullApply = true
        requestRendering()
    }

    /// Asks for a rendering of the current text. Requests made while an older one is parsing make it skip, so a
    /// burst of keystrokes costs one parse.
    private func requestRendering() {
        guard session.notice?.hidesText != true, let storage = textView.textStorage else { return }
        let request = RenderRequest(
            version: version, text: storage.string, notePath: session.path, index: index,
            listsSourceMarks: mode == .source)
        renderer.announce(version)
        let renderer = renderer
        Task { [weak self] in
            guard let rendering = await renderer.render(request) else { return }
            self?.apply(rendering)
        }
    }

    private func apply(_ rendering: EditorRendering) {
        guard rendering.version == version, let storage = textView.textStorage,
              storage.length == rendering.utf16Length
        else { return }
        if mode == .source {
            guard !textView.hasMarkedText() else {
                renderingWaitsForMarkedText = true
                return
            }
            // The source view colours only the markers; the rendering is kept for headings to scroll to and for
            // the styles applied when the view closes.
            applier.adopt(rendering)
            #if ANCLA_DEVELOPMENT
            let clock = ContinuousClock()
            let start = clock.now
            #endif
            colourMarks(rendering, in: storage)
            #if ANCLA_DEVELOPMENT
            PerfProbe.shared?.recordApply(clock.now - start)
            #endif
            pendingEdits = nil
            if let kept = pendingPlace {
                pendingPlace = nil
                place(kept)
            }
            if let target = pendingScroll {
                pendingScroll = nil
                scroll(to: target, in: rendering)
            }
            onApply?(rendering.version)
            return
        }
        guard !textView.hasMarkedText() else {
            renderingWaitsForMarkedText = true
            return
        }
        let revealedRanges = currentRevealedLines()
        let revealed = RevealedLines(revealedRanges)
        var ranges: [UTF16Range] = []
        var revealChanged = false
        if needsFullApply || applier.rendering == nil {
            ranges = [UTF16Range(location: 0, length: storage.length)]
        } else if let old = applier.rendering {
            ranges = changedRanges(from: old, to: rendering, revealed: revealed)
            // Markers and images that the selection revealed or hid since the last pass.
            let reveal = StyleApplier.revealChanges(
                in: rendering, from: RevealedLines(appliedRevealed), to: revealed, heldTables: applier.heldTables)
            revealChanged = !reveal.isEmpty
            ranges += reveal
            ranges += RenderingDiff.changedImages(
                old: old.imagePaths, new: rendering.imagePaths, ranges: rendering.plan.images.map(\.range))
            let loaded = loadedImagePaths
            if !loaded.isEmpty { ranges += StyleApplier.imageRanges(in: rendering) { loaded.contains($0) } }
            let laidOut = renderedDiagramSources
            if !laidOut.isEmpty {
                ranges += StyleApplier.diagramRanges(in: rendering, text: storage.string as NSString) {
                    laidOut.contains($0)
                }
            }
        }
        // Images and tables not yet styled for a changed column are styled with this rendering.
        if imagesNeedRestyle, !view.inLiveResize {
            imagesNeedRestyle = false
            ranges += StyleApplier.imageRanges(in: rendering) + StyleApplier.tableRanges(in: rendering)
                + StyleApplier.mathBlockRanges(in: rendering)
                + StyleApplier.diagramRanges(in: rendering, text: storage.string as NSString)
        }
        loadedImagePaths = []
        renderedDiagramSources = []
        // Diagrams queued for sources the text no longer holds are not laid out.
        let text = storage.string as NSString
        diagrams.keepQueued(Set(rendering.plan.diagrams.compactMap { diagram in
            diagram.source.end <= text.length ? text.substring(with: diagram.source.nsRange) : nil
        }))
        #if ANCLA_DEVELOPMENT
        let clock = ContinuousClock()
        let start = clock.now
        #endif
        // Blocks the selection reached or left since the last pass change height, and styles set outside an edit
        // (a new index, an image or a diagram ready) may change lines above the page: the caret's line stays.
        let outsideEdit = !needsFullApply && applier.rendering != nil && pendingEdits == nil && !ranges.isEmpty
        if revealChanged || outsideEdit {
            keepingLineInPlace(at: textView.selectedRange().location) {
                applier.apply(rendering, revealed: revealed, ranges: ranges, to: storage)
                return Self.union(ranges)
            }
        } else {
            applier.apply(rendering, revealed: revealed, ranges: ranges, to: storage)
            // Styles change line heights after the edit that laid the page out: a large edit (an undo that brings
            // back the whole note) would otherwise keep the page cut at the height of the unstyled text.
            if !ranges.isEmpty { relayOutViewport() }
        }
        #if ANCLA_DEVELOPMENT
        PerfProbe.shared?.recordApply(clock.now - start)
        #endif
        needsFullApply = false
        pendingEdits = nil
        appliedRevealed = revealedRanges
        textView.typingAttributes = applier.typingAttributes(at: textView.selectedRange().location, in: storage, version: version)
        if showsSource { leaveSource() }
        updateEditingFrame()
        if let kept = pendingPlace {
            pendingPlace = nil
            place(kept)
        }
        if let target = pendingScroll {
            pendingScroll = nil
            scroll(to: target, in: rendering)
        }
        onApply?(rendering.version)
    }

    /// What differs between the applied rendering and `new`: changed runs, markers that moved or change their look,
    /// links whose check changed, and the characters edited in between.
    private func changedRanges(
        from old: EditorRendering, to new: EditorRendering, revealed: RevealedLines
    ) -> [UTF16Range] {
        var ranges: [UTF16Range] = []
        if let edits = pendingEdits { ranges.append(edits) }
        if let runs = RenderingDiff.changedRange(
            old: old.plan.runs, new: new.plan.runs, oldLength: old.utf16Length, newLength: new.utf16Length) {
            ranges.append(runs)
        }
        if let markers = RenderingDiff.changedMarkerRange(
            old: old.plan.markers, oldRevealed: RevealedLines(appliedRevealed), new: new.plan.markers,
            newRevealed: revealed, oldLength: old.utf16Length, newLength: new.utf16Length) {
            ranges.append(markers)
        }
        ranges += RenderingDiff.changedLinks(
            old: Self.linkStates(old), new: Self.linkStates(new), edits: pendingEdits,
            delta: new.utf16Length - old.utf16Length)
        return ranges
    }

    private static func linkStates(_ rendering: EditorRendering) -> [LinkState] {
        let links = rendering.plan.links
        let checks = rendering.linkChecks
        return links.indices.map { position in
            let broken = position < checks.count && checks[position]?.problem != nil
            return LinkState(textRange: links[position].textRange, isBroken: broken)
        }
    }

    /// The lines covered by each selected range.
    private func currentRevealedLines() -> [UTF16Range] {
        let lines = rest.revealedLines(selection: textView.selectedRanges.map(\.rangeValue), in: textView.string as NSString)
        return BlockPreview.revealed(lines, previewing: previewed)
    }

    /// Ends the page's rest, when it is at rest. With `reveal`, the lines of the selection show their markup at once;
    /// a click leaves that to the selection it makes.
    func endRest(reveal: Bool) {
        guard rest.isResting else { return }
        rest.end()
        if reveal { showSelectionReveal() }
    }

    /// Puts the caret at `location`, a place the user asked for, ending the rest: its line shows its markup.
    private func placeCaret(at location: Int) {
        select(NSRange(location: location, length: 0))
    }

    /// Selects `range`, a place the user asked for, ending the rest: its lines show their markup.
    private func select(_ range: NSRange) {
        rest.end()
        textView.setSelectedRange(range)
        showSelectionReveal()
    }

    // MARK: - Links

    /// Called when a link to a note is followed: its path, the heading anchor, and whether ⌘ was held.
    var onOpenNote: ((String, String?, Bool) -> Void)?
    /// Called when a key is pressed in the text.
    var onKeyDown: (() -> Void)?

    /// The link whose visible text is under `point`, in text view coordinates, in the applied rendering.
    func link(at point: NSPoint) -> LinkHit? {
        guard mode == .styled, let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length, storage.length > 0
        else { return nil }
        // In a table drawn as a grid, the link is found by the character under the point in its cell.
        if let found = tableSource(at: point) {
            guard let character = found.character, character < storage.length,
                  let index = storage.attribute(.anclaLink, at: character, effectiveRange: nil) as? Int,
                  index < rendering.plan.links.count
            else { return nil }
            var found = hit(index, in: rendering)
            found.drawnRect = tableRect(of: found.textRange.location)
            return found
        }
        let insertion = textView.characterIndexForInsertion(at: point)
        for candidate in [insertion, insertion - 1] where candidate >= 0 && candidate < storage.length {
            guard let index = storage.attribute(.anclaLink, at: candidate, effectiveRange: nil) as? Int,
                  index < rendering.plan.links.count,
                  characterRect(candidate).insetBy(dx: -1, dy: 0).contains(point)
            else { continue }
            return hit(index, in: rendering)
        }
        return nil
    }

    private func hit(_ index: Int, in rendering: EditorRendering) -> LinkHit {
        let planned = rendering.plan.links[index]
        var check = index < rendering.linkChecks.count ? rendering.linkChecks[index] : nil
        // External links need no index to be decided.
        if check == nil, case .external(let raw) = LinkReference(destination: planned.link.destination),
           planned.link.kind != .wiki, planned.link.kind != .wikiEmbed {
            check = RepositoryIndex.LinkCheck(resolution: .external(raw), problem: nil)
        }
        let revealed = RevealedLines(currentRevealedLines()).intersects(planned.range)
        return LinkHit(
            index: index, textRange: planned.textRange.nsRange, action: check.map(LinkAction.for),
            isRevealed: revealed)
    }

    /// The rectangle of the character at `index`, in text view coordinates.
    private func characterRect(_ index: Int) -> NSRect {
        guard let window = textView.window else { return .zero }
        let screen = textView.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
        return textView.convert(window.convertFromScreen(screen), from: nil)
    }

    /// Acts on a click on a link.
    func follow(_ hit: LinkHit, newWindow: Bool) {
        hideHoverLabel()
        switch hit.action {
        case nil:
            return
        case .openNote(let path, let fragment):
            onOpenNote?(path, fragment, newWindow)
        case .openFile(let path):
            Self.openFile(path, in: session.files)
        case .revealFolder:
            NSSound.beep()
        case .openURL(let url):
            NSWorkspace.shared.open(url)
        case .refuse:
            NSSound.beep()
            showHoverLabel(for: hit)
        }
    }

    /// Opens the file at `path` of `files` in its default app, or shows it in Finder when it could run code. Only a
    /// regular file reached without following a symbolic link is opened or shown; anything else beeps.
    static func openFile(_ path: String, in files: RepositoryFiles) {
        guard let opening = fileOpening(path, in: files) else {
            NSSound.beep()
            return
        }
        let url = files.root.appending(path: path)
        switch opening {
        case .openInDefaultApp: NSWorkspace.shared.open(url)
        case .revealInFinder: NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }

    /// What a click does with the file at `path` of `files`; nil when it is not a regular file inside the folder.
    private static func fileOpening(_ path: String, in files: RepositoryFiles) -> FileOpening? {
        guard let executable = try? files.isExecutable(path) else { return nil }
        return FileOpening.decide(fileName: (path as NSString).lastPathComponent, isExecutable: executable)
    }

    // MARK: - Hover

    static let hoverDelay: Duration = .milliseconds(400)
    static let hoverGap: CGFloat = 4

    let hoverLabel = LinkHoverLabel()
    private var hoverTask: Task<Void, Never>?
    /// The link the pointer rests on, by index into the applied rendering's links.
    private var hoveredLink: Int?
    #if ANCLA_DEVELOPMENT
    /// The link the pointer rests on, for checks.
    var hoveredLinkIndex: Int? { hoveredLink }
    #endif

    private func hover(at point: NSPoint?, modifiers: NSEvent.ModifierFlags) {
        guard let point, let hit = link(at: point) else {
            // The pointer may cross from the link into its preview, which then stays.
            if hoveredLink != nil, !pointerIsOverPreview() { hideHoverLabel() }
            return
        }
        let command = modifiers.intersection([.shift, .command, .option, .control]) == [.command]
        if hit.follows(command: command), hit.action.map(Self.isRefusal) == false {
            NSCursor.pointingHand.set()
        }
        guard hoveredLink != hit.index else { return }
        hideHoverLabel()
        hoveredLink = hit.index
        if Self.previewTarget(of: hit) != nil {
            hoverTask = Task { [weak self] in
                try? await Task.sleep(for: Self.previewDelay)
                guard !Task.isCancelled, let self, self.hoveredLink == hit.index, self.mayShowPreview() else { return }
                await self.showLinkPreview(for: hit)
            }
            return
        }
        guard labelText(for: hit) != nil else { return }
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: Self.hoverDelay)
            guard !Task.isCancelled, let self, self.hoveredLink == hit.index else { return }
            self.showHoverLabel(for: hit)
        }
    }

    private static func isRefusal(_ action: LinkAction) -> Bool {
        if case .refuse = action { return true }
        return false
    }

    /// What the label says over a link, and whether it warns; nil for links that open a note or a document.
    func labelText(for hit: LinkHit) -> (text: String, warns: Bool)? {
        switch hit.action {
        case .refuse(.broken(let problem))?: (Localized.linkProblem(problem), true)
        case .refuse(.unsupportedScheme)?: (Localized.linkRefusal(.unsupportedScheme), false)
        case .openURL(let url)?: (url.absoluteString, false)
        case .openFile(let path)?:
            Self.fileOpening(path, in: session.files) == .revealInFinder ? (String(localized: "Shows the file in Finder."), false) : nil
        default: nil
        }
    }

    /// Shows the label for `hit` under the first line of its text.
    func showHoverLabel(for hit: LinkHit) {
        guard let (text, warns) = labelText(for: hit), let window = view.window else { return }
        let theme = applier.theme
        let line: NSRect
        if let drawn = hit.drawnRect {
            line = view.convert(drawn, from: textView)
        } else {
            let screen = textView.firstRect(forCharacterRange: hit.textRange, actualRange: nil)
            line = view.convert(window.convertFromScreen(screen), from: nil)
        }
        let bounds = view.bounds
        hoverLabel.show(
            text, color: warns ? theme.amber : theme.muted, paper: theme.paper, rule: theme.rule,
            maximumWidth: bounds.width - 32)
        let size = hoverLabel.frame.size
        let x = min(max(16, line.minX), bounds.width - size.width - 16)
        let y = view.isFlipped ? line.maxY + Self.hoverGap : line.minY - Self.hoverGap - size.height
        hoverLabel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
        hoveredLink = hit.index
    }

    func hideHoverLabel() {
        hoverTask?.cancel()
        hoverTask = nil
        hoveredLink = nil
        hoverLabel.isHidden = true
        hideLinkPreview()
    }

    @objc private func clipViewDidScroll(_ notification: Notification) {
        if !hoverLabel.isHidden || hoverTask != nil || !linkPreview.isHidden { hideHoverLabel() }
        editingFramesFollowScroll()
    }

    // MARK: - Link preview

    static let previewDelay: Duration = .milliseconds(500)
    /// No preview shows this soon after a key goes down.
    static let typingPause: Duration = .milliseconds(1000)
    /// The least room kept between the preview and the window's edges.
    static let previewMargin: CGFloat = 8

    /// The start of the linked note, over the page; it lives in the window's content view, above the panels.
    let linkPreview = LinkPreviewView()
    private let previewLoader = LinkPreviewLoader()
    /// The link whose preview shows.
    private var previewHit: LinkHit?
    private var lastKeyDown: ContinuousClock.Instant?
    private var isSelectingWithMouse = false
    /// The unsaved text of the note at a path, when a window holds it with unsaved edits.
    var unsavedText: ((String) -> String?)?

    /// The note and anchor a link previews: a note of the folder, a folder's readme, or a heading of a note.
    static func previewTarget(of hit: LinkHit) -> (path: String, fragment: String?)? {
        guard case .openNote(let path, let fragment)? = hit.action else { return nil }
        return (path, fragment)
    }

    /// Whether a preview may appear now: not while typing, selecting or dragging, nor in the source view or a
    /// window in the background.
    private func mayShowPreview() -> Bool {
        if let lastKeyDown, ContinuousClock.now - lastKeyDown < Self.typingPause { return false }
        guard mode == .styled, !showsSource, !isSelectingWithMouse, NSEvent.pressedMouseButtons == 0,
              view.window?.isKeyWindow == true, !textView.hasMarkedText()
        else { return false }
        return true
    }

    /// Reads the note `hit` leads to, off the main thread, and shows its preview under the link, unless the pointer
    /// left the link meanwhile.
    func showLinkPreview(for hit: LinkHit) async {
        guard let (path, fragment) = Self.previewTarget(of: hit) else { return }
        let unsaved = path == session.path ? textView.string : unsavedText?(path)
        let preview = await previewLoader.preview(
            of: path, fragment: fragment, unsaved: unsaved, files: session.files, index: index)
        guard let preview, !Task.isCancelled, hoveredLink == hit.index, let window = view.window,
              let content = window.contentView
        else { return }
        if linkPreview.superview !== content { content.addSubview(linkPreview) }
        let line = linkRect(of: hit, in: content)
        let area = content.convert(window.contentLayoutRect, from: nil)
            .insetBy(dx: Self.previewMargin, dy: Self.previewMargin)
        linkPreview.show(preview, theme: applier.theme, maximumWidth: area.width)
        // Below the link when it fits, else above it, else on the side with more room, cut to fit there.
        let flipped = content.isFlipped
        let roomBelow = (flipped ? area.maxY - line.maxY : line.minY - area.minY) - Self.hoverGap
        let roomAbove = (flipped ? line.minY - area.minY : area.maxY - line.maxY) - Self.hoverGap
        let natural = linkPreview.naturalHeight
        let below = natural <= roomBelow || (natural > roomAbove && roomBelow >= roomAbove)
        if natural > (below ? roomBelow : roomAbove) {
            linkPreview.show(
                preview, theme: applier.theme, maximumWidth: area.width, maximumHeight: below ? roomBelow : roomAbove)
        }
        let size = linkPreview.frame.size
        // Too little room on either side to leave the link uncovered: none shows.
        guard size.height <= max(roomBelow, roomAbove) else { return hideLinkPreview() }
        let x = min(max(area.minX, line.minX), area.maxX - size.width)
        let y: CGFloat
        switch (below, flipped) {
        case (true, true): y = line.maxY + Self.hoverGap
        case (true, false): y = line.minY - Self.hoverGap - size.height
        case (false, true): y = line.minY - Self.hoverGap - size.height
        case (false, false): y = line.maxY + Self.hoverGap
        }
        let clampedY = min(max(area.minY, y), area.maxY - size.height)
        linkPreview.setFrameOrigin(NSPoint(x: x.rounded(), y: clampedY.rounded()))
        content.addSubview(linkPreview, positioned: .above, relativeTo: nil)
        previewHit = hit
    }

    /// The rectangle of the first line of `hit`'s text, in `target`'s coordinates.
    private func linkRect(of hit: LinkHit, in target: NSView) -> NSRect {
        if let drawn = hit.drawnRect { return target.convert(drawn, from: textView) }
        guard let window = target.window else { return .zero }
        let screen = textView.firstRect(forCharacterRange: hit.textRange, actualRange: nil)
        return target.convert(window.convertFromScreen(screen), from: nil)
    }

    private func hideLinkPreview() {
        previewHit = nil
        linkPreview.isHidden = true
    }

    /// Whether the pointer is over the preview, or in the gap between it and its link.
    private func pointerIsOverPreview() -> Bool {
        guard !linkPreview.isHidden, let window = view.window, let superview = linkPreview.superview else {
            return false
        }
        let point = superview.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return linkPreview.frame.insetBy(dx: 0, dy: -(Self.hoverGap + 2)).contains(point)
    }

    /// The pointer left the preview: it hides, unless the pointer went back onto its link.
    private func pointerLeftPreview() {
        guard let previewHit, let window = view.window else { return }
        let point = textView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if textView.visibleRect.contains(point), link(at: point)?.index == previewHit.index { return }
        hideHoverLabel()
    }

    private func previewClicked(_ modifiers: NSEvent.ModifierFlags) {
        guard let hit = previewHit else { return }
        let command = modifiers.intersection([.shift, .command, .option, .control]) == [.command]
        follow(hit, newWindow: command)
    }

    #if ANCLA_DEVELOPMENT
    /// Shows the preview of `hit` at once, as a pointer resting on it would.
    func showLinkPreviewNow(for hit: LinkHit) async {
        hideHoverLabel()
        hoveredLink = hit.index
        await showLinkPreview(for: hit)
    }
    #endif

    @objc private func windowDidResignKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === view.window else { return }
        hideHoverLabel()
        // The release of ⌘ goes to the window that has the keys now.
        heldCommand.reset()
        heldCommandChanged()
    }

    // MARK: - Tables

    /// Where a point of the text view falls in the source of a table drawn as a grid: the caret's place and the
    /// character under the point, as offsets in the text. Nil when no table row is drawn there.
    func tableSource(at point: NSPoint) -> (caret: Int, character: Int?)? {
        guard mode == .styled, !showsSource, let layout = textView.textLayoutManager,
              let content = layout.textContentManager
        else { return nil }
        let origin = textView.textContainerOrigin
        let inContainer = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard let fragment = layout.textLayoutFragment(for: inContainer) as? BlockLayoutFragment,
              let start = fragment.textElement?.elementRange?.location
        else { return nil }
        let frame = fragment.layoutFragmentFrame
        guard let found = fragment.tableSource(at: CGPoint(x: inContainer.x - frame.minX, y: inContainer.y - frame.minY))
        else { return nil }
        let paragraph = content.offset(from: content.documentRange.location, to: start)
        let length = (textView.string as NSString).length
        return (min(paragraph + found.caret, length), found.character.map { min(paragraph + $0, length) })
    }

    /// Where the character at `index` is drawn in a table drawn as a grid, in text view coordinates; nil when no
    /// grid shows it.
    func tableRect(of index: Int) -> NSRect? {
        guard mode == .styled, !showsSource, let layout = textView.textLayoutManager,
              let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: index),
              let fragment = layout.textLayoutFragment(for: location) as? BlockLayoutFragment,
              let start = fragment.textElement?.elementRange?.location
        else { return nil }
        let paragraph = content.offset(from: content.documentRange.location, to: start)
        guard let rect = fragment.tableRect(source: index - paragraph) else { return nil }
        let frame = fragment.layoutFragmentFrame
        let origin = textView.textContainerOrigin
        return rect.offsetBy(dx: frame.minX + origin.x, dy: frame.minY + origin.y)
    }

    /// Shows the table drawn as a grid under `point` as its rows, with the caret in the source of the cell under the
    /// point, and returns a point of the text view inside that source: on the character under the point, on the
    /// side where the caret went. Nil when no grid is drawn under `point`.
    func revealTable(at point: NSPoint) -> NSPoint? {
        guard let found = tableSource(at: point) else { return nil }
        rest.end()
        selectionByGridClick = true
        textView.setSelectedRange(NSRange(location: found.caret, length: 0))
        selectionByGridClick = false
        let character = found.character.map { NSRange(location: $0, length: 1) }
        guard let rect = segmentRect(character ?? NSRange(location: found.caret, length: 0)) else { return nil }
        textView.scrollToVisible(rect)
        guard let character else { return NSPoint(x: rect.minX, y: rect.midY) }
        let side: CGFloat = found.caret > character.location ? 0.75 : 0.25
        return NSPoint(x: rect.minX + rect.width * side, y: rect.midY)
    }

    /// The rectangle of the first segment of `range` as laid out now, in text view coordinates.
    private func segmentRect(_ range: NSRange) -> NSRect? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: range.location),
              let end = content.location(start, offsetBy: range.length),
              let textRange = NSTextRange(location: start, end: end)
        else { return nil }
        layout.ensureLayout(for: textRange)
        var found: CGRect?
        layout.enumerateTextSegments(in: textRange, type: .standard, options: []) { _, frame, _, _ in
            found = frame
            return false
        }
        let origin = textView.textContainerOrigin
        return found.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }

    /// While the mouse selects, tables keep the look they had when it went down, so the text under the pointer stays
    /// in place; once it is up, they show as their rows or as grids for the selection.
    private func mouseSelection(began: Bool) {
        isSelectingWithMouse = began
        if began { hideHoverLabel() }
        if began, rest.isResting {
            // The click places the caret: its selection, not the parked caret, shows its markup.
            rest.end()
            restEndedByClick = true
        }
        // A click on the parked caret leaves the selection as it was, and no change of it reveals the line.
        let revealsAfterClick = !began && restEndedByClick
        if revealsAfterClick { restEndedByClick = false }
        defer { if revealsAfterClick { showSelectionReveal() } }
        guard mode == .styled, !showsSource, let storage = textView.textStorage,
              let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length
        else {
            applier.heldTables = nil
            return
        }
        if began {
            applier.heldTables = applier.tablesShownAsRows(in: rendering, revealed: RevealedLines(appliedRevealed))
            return
        }
        guard let held = applier.heldTables else { return }
        applier.heldTables = nil
        defer { updateEditingFrame() }
        let revealedRanges = currentRevealedLines()
        let revealed = RevealedLines(revealedRanges)
        let changed = rendering.plan.tables.filter { table in
            held.contains(table.range.location) != revealed.intersects(StyleApplier.owner(of: table))
        }
        guard !changed.isEmpty else { return }
        appliedRevealed = revealedRanges
        keepingLineInPlace(at: textView.selectedRange().location) {
            applier.apply(rendering, revealed: revealed, ranges: changed.map(\.range), to: storage)
            return Self.union(changed.map(\.range))
        }
    }

    // MARK: - Places

    /// Where the page scrolls once a rendering of its text is applied.
    enum ScrollTarget: Equatable {
        /// The heading whose anchor this is.
        case heading(String)
        case location(NoteLocation)
        /// The start of a 1-based line, as the index numbers them.
        case line(Int)
        /// A range of the text, in UTF-16 offsets, selected.
        case range(UTF16Range)
    }

    private var pendingScroll: ScrollTarget?

    /// Scrolls to `target` now when the applied rendering matches the text, else when the next one is applied.
    func scroll(to target: ScrollTarget) {
        guard let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length
        else {
            pendingScroll = target
            return
        }
        pendingScroll = nil
        scroll(to: target, in: rendering)
    }

    private func scroll(to target: ScrollTarget, in rendering: EditorRendering) {
        let length = (textView.string as NSString).length
        switch target {
        case .heading(let fragment):
            let slug = fragment.lowercased()
            guard let heading = rendering.plan.headings.first(where: { $0.slug == slug }) else { return }
            placeCaret(at: heading.range.location)
            let visible = scrollView.contentView.bounds.height - scrollView.contentInsets.top
            scrollLine(at: heading.range.location, below: (visible / 4).rounded())
        case .location(let location):
            placeCaret(at: min(location.selection, length))
            scrollLine(at: min(location.scrollOffset, length), below: 0)
        case .line(let line):
            let offset = min(LineOffset.utf16Offset(ofLine: line, in: textView.string), length)
            placeCaret(at: offset)
            let visible = scrollView.contentView.bounds.height - scrollView.contentInsets.top
            scrollLine(at: offset, below: (visible / 4).rounded())
        case .range(let range):
            let location = min(max(range.location, 0), length)
            let end = min(max(range.end, location), length)
            let text = textView.string as NSString
            // Never cuts a character in two, should the text have changed since the range was found.
            let start = location < length ? text.rangeOfComposedCharacterSequence(at: location).location : location
            let stop = end > start && end < length ? NSMaxRange(text.rangeOfComposedCharacterSequence(at: end - 1)) : end
            select(NSRange(location: start, length: stop - start))
            let visible = scrollView.contentView.bounds.height - scrollView.contentInsets.top
            scrollLine(at: start, below: (visible / 4).rounded())
        }
    }

    /// Scrolls so the line holding the character at `offset` starts `gap` points below the title bar.
    private func scrollLine(at offset: Int, below gap: CGFloat) {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager else { return }
        let start = content.documentRange.location
        guard let location = content.location(start, offsetBy: offset) else { return }
        layout.ensureLayout(for: NSTextRange(location: start, end: location) ?? NSTextRange(location: start))
        guard let fragment = layout.textLayoutFragment(for: location) else { return }
        var top = fragment.layoutFragmentFrame.minY + textView.textContainerOrigin.y
        if offset > 0, let line = fragment.textLineFragments.first(where: {
            let range = $0.characterRange
            let lineStart = content.offset(from: start, to: fragment.rangeInElement.location) + range.location
            return offset >= lineStart && offset < lineStart + max(range.length, 1)
        }) {
            top += line.typographicBounds.minY
        }
        if offset == 0 { top = 0 }
        let clip = scrollView.contentView
        let wanted = NSPoint(x: clip.bounds.minX, y: top - scrollView.contentInsets.top - gap)
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: wanted, size: clip.bounds.size)).origin)
        scrollView.reflectScrolledClipView(clip)
        relayOutViewport()
    }

    /// The caret and the first character visible under the title bar.
    func currentLocation() -> NoteLocation {
        let clip = scrollView.contentView
        let point = NSPoint(
            x: textView.textContainerOrigin.x + 1, y: clip.bounds.minY + scrollView.contentInsets.top + 1)
        let first = clip.bounds.minY + scrollView.contentInsets.top <= textView.textContainerOrigin.y
            ? 0 : textView.characterIndexForInsertion(at: point)
        return NoteLocation(path: session.path, selection: textView.selectedRange().location, scrollOffset: first)
    }

    // MARK: - NSTextStorageDelegate

    /// In the source view, edited characters take the source style at once: an Undo or Redo brings back the
    /// attributes the characters had when they were removed, which may be the styled page's.
    nonisolated func textStorage(
        _ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters), editedRange.length > 0 else { return }
        MainActor.assumeIsolated {
            // The text view's storage, which is the one being edited.
            guard showsSource, let storage = textView.textStorage else { return }
            storage.setAttributes(applier.theme.source, range: editedRange)
        }
    }

    nonisolated func textStorage(
        _ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            charactersDidChange(in: UTF16Range(editedRange), delta: delta)
        }
    }

    private func charactersDidChange(in edited: UTF16Range, delta: Int) {
        version += 1
        pendingPlace = nil
        // The text changed under the preview (a reload from disk): the block shows as it did, and the next rendering
        // reveals its lines again.
        if previewed != nil {
            previewed = nil
            heldCommand.otherInput()
            stopHeldCommandTimer()
            showsCaret(true)
        }
        // Text changed while the mouse is down (a drop): the held tables' offsets are stale, so the hold ends and the
        // next rendering styles the whole note.
        if applier.heldTables != nil {
            applier.heldTables = nil
            needsFullApply = true
        }
        // Undo and Redo change the storage without passing through `didChangeText`.
        if let undo = textView.undoManager, undo.isUndoing || undo.isRedoing {
            session.textChanged(to: textView.string, byUndo: true)
        }
        let moved = pendingEdits?.adjusted(forEdit: edited, delta: delta)
        pendingEdits = moved?.union(edited) ?? edited
        appliedRevealed = appliedRevealed.map { $0.adjusted(forEdit: edited, delta: delta) }
        if !framedBlocks.isEmpty {
            framedBlocks = EditingFrame.adjusted(framedBlocks, forEdit: edited, delta: delta)
            framesNeedEdit = true
            textView.laidOut = false
        }
        if let line = pendingTopLine, line > edited.location {
            pendingTopLine = line >= edited.end - delta ? line + delta : edited.location
        }
        if showsSource, let storage = textView.textStorage {
            gutter.lineStarts.apply(edit: edited, delta: delta, in: storage.mutableString)
            gutter.refresh()
            let digits = String(gutter.lineStarts.count).count
            if digits != gutterDigits {
                gutterDigits = digits
                view.needsLayout = true
            }
        }
        requestRendering()
    }

    // MARK: - NSTextViewDelegate

    /// The rest ended at the mouse down of the click being tracked.
    private var restEndedByClick = false

    /// True while a click in a table drawn as a grid puts the caret in the source of the cell under the pointer.
    private var selectionByGridClick = false

    /// Markup shows where the selection is: markers whose element touches a selected line are restyled at once
    /// when the applied rendering still matches the text; otherwise the pending rendering does it.
    /// Typing attributes follow the caret at once, even while a rendering is pending, so text typed after hidden
    /// markup never takes the hidden style.
    func textViewDidChangeSelection(_ notification: Notification) {
        rest.selectionChanged(to: textView.selectedRanges.map(\.rangeValue))
        if let previewed, !selectionLies(in: previewed) {
            self.previewed = nil
            showsCaret(true)
        }
        showSelectionReveal()
    }

    /// Restyles the markers whose reveal changed since the last pass, and frames the block being edited. The line at
    /// `anchor` stays in place on the page; the caret's line when nil.
    private func showSelectionReveal(keeping anchor: Int? = nil) {
        guard let storage = textView.textStorage, !textView.hasMarkedText() else { return }
        guard !showsSource else {
            textView.typingAttributes = applier.theme.source
            return
        }
        defer {
            textView.typingAttributes = applier.typingAttributes(at: textView.selectedRange().location, in: storage, version: version)
        }
        guard let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length
        else { return }
        let revealedRanges = currentRevealedLines()
        let revealed = RevealedLines(revealedRanges)
        let changed = applier.markersChanging(from: RevealedLines(appliedRevealed), to: revealed)
        appliedRevealed = revealedRanges
        if !changed.isEmpty {
            keepingLineInPlace(at: anchor ?? textView.selectedRange().location, clicked: selectionByGridClick) {
                applier.apply(rendering, revealed: revealed, ranges: changed, to: storage)
                return Self.union(changed)
            }
        }
        updateEditingFrame()
    }

    // MARK: - Editing frame

    /// Space between the frame and the text it surrounds, at the sides and above and below.
    static let editingFrameSides: CGFloat = 6
    static let editingFrameEnds: CGFloat = 4

    /// The blocks framed, moved by the edits made since the rendering they were found in.
    private var framedBlocks: [FramedBlock] = []
    /// An edit moved `framedBlocks` since their frames were drawn.
    private var framesNeedEdit = false

    /// Frames the block that shows as its markdown because the selection is in it, from the applied rendering: only
    /// when the whole selection lies in that one block (a selection across blocks, such as Select All, frames none).
    /// Kept as they are while a newer rendering is pending; none in the source view.
    private func updateEditingFrame() {
        guard mode == .styled, !showsSource, let storage = textView.textStorage else {
            framedBlocks = []
            framesNeedEdit = false
            textView.setEditingFrames([])
            return
        }
        guard let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length
        else { return }
        let paths = rendering.imagePaths
        let text = storage.string as NSString
        let shown = EditingFrame.blocks(
            in: rendering.plan, text: text, revealed: RevealedLines(appliedRevealed),
            heldTables: applier.heldTables, isDrawn: { $0 < paths.count && paths[$0] != nil })
        framedBlocks = EditingFrame.editing(shown, selected: appliedRevealed, text: text)
        framesNeedEdit = false
        drawEditingFrames()
    }

    /// Draws the frames of the framed blocks moved by an edit, before the page shows the edit: a line break typed in
    /// a block grows its frame at once, ahead of the rendering of the new text.
    /// Also draws them again when the first framed block's lines moved since its frame was drawn: lines above it laid
    /// out after the frame was drawn take their real heights then, and push the block down or up.
    private func editingFramesFollowEdit() {
        guard framesNeedEdit else {
            if let drawnTop = framedBlockTop, let block = framedBlocks.first, fragmentTop(block) != drawnTop {
                drawEditingFrames()
            }
            return
        }
        framesNeedEdit = false
        guard mode == .styled, !showsSource, let storage = textView.textStorage,
              framedBlocks.allSatisfy({ $0.lines.end <= storage.length })
        else { return }
        // The lines after the edit take their new places in the viewport's layout, which the text view's layout
        // pass has already done when it ran since the edit.
        if !textView.laidOut { textView.textLayoutManager?.textViewportLayoutController.layoutViewport() }
        drawEditingFrames()
    }

    /// The top of the first line of the first framed block when its frame was drawn, in the text container.
    private var framedBlockTop: CGFloat?

    /// The top of the first line of `block`, in the text container, as the layout has it now.
    private func fragmentTop(_ block: FramedBlock) -> CGFloat? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: block.lines.location)
        else { return nil }
        return layout.textLayoutFragment(for: start)?.layoutFragmentFrame.minY
    }

    private func drawEditingFrames() {
        framedBlockTop = framedBlocks.first.flatMap(fragmentTop)
        let theme = applier.theme
        let fill = theme.paper.blended(withFraction: 0.4, of: theme.code) ?? theme.code
        var cut = false
        let previewable = framedBlocks.count == 1 && applier.rendering.map { rendering in
            framedBlocks.allSatisfy { BlockPreview.isPreviewable($0, in: rendering.plan) }
        } == true
        textView.setEditingFrames(framedBlocks.compactMap { block in
            guard let found = editingFrameRect(block) else { return nil }
            if found.cut { cut = true }
            guard let rect = found.rect else { return nil }
            var look = EditorTextView.EditingFrameLook(
                rect: rect, fill: block.kind == .code ? nil : fill, border: theme.muted)
            if previewable, !found.cut || rect.minY > textView.visibleRect.minY {
                let hint = previewHint(code: block.kind == .code)
                look.hint = hint
                look.hintOrigin = previewHintOrigin(hint.size(), block: block, frame: rect)
            }
            return look
        })
        editingFramesCut = cut
    }

    /// A framed block reaches past the lines laid out around the page: its frame is drawn again as the page scrolls.
    private var editingFramesCut = false

    /// Draws again the frames cut at the edges of the lines around the page, for the page scrolled to.
    private func editingFramesFollowScroll() {
        guard editingFramesCut, !framedBlocks.isEmpty, mode == .styled, !showsSource,
              let storage = textView.textStorage, framedBlocks.allSatisfy({ $0.lines.end <= storage.length })
        else { return }
        drawEditingFrames()
    }

    /// The frame of `block` in text view coordinates: around a code block's fill, else around its lines of text
    /// with room at the sides and above and below, across the whole column. Only the lines of the block from half a
    /// page above the visible part to half a page below it are laid out: a block reaching past them is `cut` there,
    /// its frame ending out of sight, and a block lying wholly past them has no rect.
    private func editingFrameRect(_ block: FramedBlock) -> (rect: NSRect?, cut: Bool)? {
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let container = layout.textContainer,
              let start = content.location(content.documentRange.location, offsetBy: block.lines.location),
              let end = content.location(content.documentRange.location, offsetBy: block.lines.end)
        else { return nil }
        let origin = textView.textContainerOrigin
        let visible = textView.visibleRect
        let reachTop = max(0, visible.minY - origin.y - visible.height / 2)
        let reachBottom = visible.maxY - origin.y + visible.height / 2
        // A block that starts above the reach is walked from the line at its top.
        var from = start
        var cutTop = false
        if let atTop = layout.textLayoutFragment(for: CGPoint(x: 0, y: reachTop)),
           atTop.rangeInElement.location.compare(start) == .orderedDescending {
            guard atTop.rangeInElement.location.compare(end) == .orderedAscending else { return (nil, true) }
            from = atTop.rangeInElement.location
            cutTop = true
        }
        var first: NSTextLayoutFragment?
        var last: NSTextLayoutFragment?
        var cutBottom = false
        layout.enumerateTextLayoutFragments(from: from, options: [.ensuresLayout]) { fragment in
            if first != nil, fragment.rangeInElement.location.compare(end) != .orderedAscending { return false }
            if fragment.layoutFragmentFrame.minY > reachBottom {
                cutBottom = true
                return false
            }
            if first == nil { first = fragment }
            last = fragment
            return true
        }
        guard let first, let last else { return (nil, cutTop || cutBottom) }
        let padding = container.lineFragmentPadding
        let left = origin.x + padding
        let width = container.size.width - 2 * padding
        let rect: NSRect
        if block.kind == .code {
            let top = first.layoutFragmentFrame.minY + ((first as? BlockLayoutFragment)?.codeMargins.above ?? 0)
            let bottom = last.layoutFragmentFrame.maxY - ((last as? BlockLayoutFragment)?.codeMargins.below ?? 0)
            // The border sits just outside the block's fill.
            rect = NSRect(x: left, y: origin.y + top, width: width, height: bottom - top).insetBy(dx: -1, dy: -1)
        } else {
            let top = first.layoutFragmentFrame.minY + (first.textLineFragments.first?.typographicBounds.minY ?? 0)
            let bottom = last.layoutFragmentFrame.minY
                + (last.textLineFragments.last?.typographicBounds.maxY ?? last.layoutFragmentFrame.height)
            rect = NSRect(x: left, y: origin.y + top, width: width, height: bottom - top)
                .insetBy(dx: -Self.editingFrameSides, dy: -Self.editingFrameEnds)
        }
        // A cut edge goes past the reach, out of sight.
        let top = cutTop ? min(rect.minY, origin.y + reachTop - Self.editingFrameEnds) : rect.minY
        let bottom = cutBottom ? max(rect.maxY, origin.y + reachBottom + Self.editingFrameEnds) : rect.maxY
        return (NSRect(x: rect.minX, y: top, width: rect.width, height: bottom - top), cutTop || cutBottom)
    }

    // MARK: - Preview while ⌘ is held

    /// The framed block shown rendered while ⌘ is held alone: its lines reveal nothing, so it looks as it does with
    /// the selection elsewhere. The text and the selection stay as they are.
    private(set) var previewed: FramedBlock?
    private var heldCommand = HeldCommand()
    private var heldCommandTimer: Timer?
    private var eventMonitor: Any?

    override func viewDidAppear() {
        super.viewDidAppear()
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            self?.heldCommandSaw(event)
            return event
        }
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        heldCommand.reset()
        heldCommandChanged()
    }

    /// Follows ⌘ through the app's events before they are handled: a key or a click anywhere spends the press and
    /// ends the preview first, so the key or click then acts on the block as markdown.
    func heldCommandSaw(_ event: NSEvent) {
        switch event.type {
        case .flagsChanged:
            guard let window = view.window, event.window === window else { return }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let others = !flags.intersection([.shift, .option, .control, .function]).isEmpty
            heldCommand.modifiersChanged(
                command: flags.contains(.command), others: others, at: ProcessInfo.processInfo.systemUptime)
        default:
            heldCommand.otherInput()
        }
        heldCommandChanged()
    }

    private func heldCommandChanged() {
        switch heldCommand.phase {
        case .waiting(let since):
            guard heldCommandTimer == nil else { break }
            let wait = max(0, since + HeldCommand.delay - ProcessInfo.processInfo.systemUptime)
            let timer = Timer(timeInterval: wait + 0.005, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.heldCommandTimerFired() }
            }
            RunLoop.main.add(timer, forMode: .common)
            heldCommandTimer = timer
        case .showing:
            break
        case .idle, .spent:
            stopHeldCommandTimer()
        }
        if !heldCommand.shows { endPreview() }
    }

    private func heldCommandTimerFired() {
        heldCommandTimer = nil
        if heldCommand.tick(at: ProcessInfo.processInfo.systemUptime) {
            startPreview()
        } else {
            heldCommandChanged()
        }
    }

    private func stopHeldCommandTimer() {
        heldCommandTimer?.invalidate()
        heldCommandTimer = nil
    }

    /// Shows the block being edited rendered, when it is the one framed block and can be: display math, a table, a
    /// `math` or `mermaid` block, in the styled view with the keys in the text.
    private func startPreview() {
        guard previewed == nil, mode == .styled, !showsSource, !textView.hasMarkedText(), !rest.isResting,
              view.window?.firstResponder === textView, framedBlocks.count == 1, let block = framedBlocks.first,
              let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length, BlockPreview.isPreviewable(block, in: rendering.plan),
              selectionLies(in: block)
        else { return }
        previewed = block
        showsCaret(false)
        showSelectionReveal(keeping: Self.lineAbove(block))
    }

    /// Shows the previewed block as markdown again, its top line where it was.
    private func endPreview() {
        guard let block = previewed else { return }
        previewed = nil
        showsCaret(true)
        showSelectionReveal(keeping: Self.lineAbove(block))
    }

    /// A character of the line above `block`, which the block changing height never moves; the block's own start
    /// when it starts the text.
    private static func lineAbove(_ block: FramedBlock) -> Int {
        max(0, block.lines.location - 1)
    }

    /// Whether every selected range lies inside the lines of `block`.
    private func selectionLies(in block: FramedBlock) -> Bool {
        textView.selectedRanges.map(\.rangeValue).allSatisfy {
            $0.location >= block.lines.location && NSMaxRange($0) <= block.lines.end + 1
        }
    }

    /// The caret is drawn in ink, or not at all while the block it is in shows rendered.
    private func showsCaret(_ shows: Bool) {
        textView.insertionPointColor = shows ? applier.theme.ink : .clear
    }

    /// The hint at the top right of a framed block that holding ⌘ previews: the code fill's label colour over code.
    private func previewHint(code: Bool) -> NSAttributedString {
        let theme = applier.theme
        return NSAttributedString(string: String(localized: "Hold ⌘ to preview"), attributes: [
            .font: NSFont.systemFont(ofSize: Self.previewHintSize),
            .foregroundColor: code ? theme.codeLabel : theme.muted,
        ])
    }

    static let previewHintSize: CGFloat = 11
    /// Room kept between the end of the block's first line and the hint beside it.
    static let previewHintGap: CGFloat = 12
    /// Room between the hint above a frame and the frame's top edge.
    static let previewHintLift: CGFloat = 3

    /// Where the hint of size `size` sits for `block`, framed by `frame`, in text view coordinates: at the right end
    /// of the block's first line, where a code block writes its language, when that line leaves room for it;
    /// otherwise just above the frame's top edge, right-aligned with the text, so it never covers the block's text.
    private func previewHintOrigin(_ size: NSSize, block: FramedBlock, frame: NSRect) -> NSPoint {
        let code = block.kind == .code
        // The code fill lies 1 point inside the frame; the text column, the frame's side room inside it.
        let right = code ? frame.maxX - 1 - BlockLayoutFragment.languageLabelRight : frame.maxX - Self.editingFrameSides
        let above = NSPoint(x: right - size.width, y: frame.minY - Self.previewHintLift - size.height)
        guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let start = content.location(content.documentRange.location, offsetBy: block.lines.location),
              let fragment = layout.textLayoutFragment(for: start), let line = fragment.textLineFragments.first
        else { return above }
        let origin = textView.textContainerOrigin
        let lineTop = origin.y + fragment.layoutFragmentFrame.minY + line.typographicBounds.minY
        let lineText = line.attributedString.string as NSString
        var end = NSMaxRange(line.characterRange)
        while end > line.characterRange.location, [10, 13].contains(lineText.character(at: end - 1)) { end -= 1 }
        let textEnd = origin.x + fragment.layoutFragmentFrame.minX + line.typographicBounds.minX
            + line.locationForCharacter(at: end).x
        let top = code
            ? frame.minY + 1 + BlockLayoutFragment.languageLabelTop
            : (lineTop + line.typographicBounds.height / 2 - size.height / 2).rounded()
        guard textEnd + Self.previewHintGap <= right - size.width else { return above }
        return NSPoint(x: right - size.width, y: top)
    }

    /// The smallest range holding every range of `ranges`; nil when there is none.
    private static func union(_ ranges: [UTF16Range]) -> NSRange? {
        guard let start = ranges.map(\.location).min(), let end = ranges.map(\.end).max() else { return nil }
        return NSRange(location: start, length: end - start)
    }
}
