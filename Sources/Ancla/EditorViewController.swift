import AnclaCore
import AnclaEditor
import AppKit

/// The page of a note window: the text in a centred column that scrolls under the transparent title bar, the save
/// indicator, and the notice shown in place of the text when the note cannot be edited. Styles the text live from a
/// background parse.
@MainActor
final class EditorViewController: NSViewController, NSTextStorageDelegate, NSTextViewDelegate {
    static let columnCharacters: CGFloat = 72
    static let minimumMargin: CGFloat = 48
    static let topInset: CGFloat = 56
    static let bottomSpace: CGFloat = 120

    let session: NoteSession
    let textView: EditorTextView
    let indicator = SaveIndicatorView()
    private let scrollView = NSScrollView()
    private let noticeLabel = NSTextField(wrappingLabelWithString: "")
    private var appliedColumn: (width: CGFloat, inset: CGFloat)?
    private var appliedTopInset: CGFloat?

    // MARK: Rendering state

    private let renderer = BackgroundRenderer()
    let applier: StyleApplier
    /// Links are checked against it; set when the folder's index is rebuilt.
    var index: RepositoryIndex? {
        didSet { renderAll() }
    }
    /// Grows with every change of the characters.
    private(set) var version = 0
    /// Characters changed since the applied rendering, in the current text.
    private var pendingEdits: UTF16Range?
    /// The lines that were revealed when the applied attributes were set, in the current text.
    private var appliedRevealed: [UTF16Range] = []
    /// The next rendering restyles the whole text.
    private var needsFullApply = true
    /// Called after each rendering is applied, with its version (perf probe and snapshots).
    var onApply: ((Int) -> Void)?
    /// Images decoded while a rendering was pending: the next rendering restyles their lines.
    private var loadedImagePaths: Set<String> = []

    init(session: NoteSession, theme: ThemeAttributes, index: RepositoryIndex?, images: ImageCache?) {
        self.session = session
        self.index = index
        applier = StyleApplier(theme: theme)
        applier.images = images
        textView = TextKitSetup.makeTextView(columnWidth: 600, theme: theme)
        super.init(nibName: nil, bundle: nil)
        textView.delegate = self
        textView.textStorage?.delegate = self
        textView.taskBoxAt = { [weak self] index in self?.taskBox(at: index) }
        textView.onMarkedTextEnded = { [weak self] in self?.markedTextEnded() }
        if let images {
            NotificationCenter.default.addObserver(
                self, selector: #selector(imageDidLoad(_:)), name: ImageCache.didLoad, object: images)
        }
    }

    /// Styles again the lines of the images read from the path just decoded.
    @objc private func imageDidLoad(_ notification: Notification) {
        guard let path = notification.userInfo?[ImageCache.pathKey] as? String else { return }
        guard let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length, !textView.hasMarkedText()
        else {
            loadedImagePaths.insert(path)
            return
        }
        let ranges = StyleApplier.imageRanges(in: rendering) { $0 == path }
        guard !ranges.isEmpty else { return }
        applier.apply(rendering, revealed: RevealedLines(currentRevealedLines()), ranges: ranges, to: storage)
        relayOutViewport()
    }

    /// Lays out the visible fragments again at once. An attribute change made outside an edit (an image that
    /// finished decoding) moves the lines below it, and the visible fragments otherwise keep their old places until
    /// the next edit or scroll.
    private func relayOutViewport() {
        textView.textLayoutManager?.textViewportLayoutController.layoutViewport()
    }

    /// Styles every image line again, after the column width or the screen's resolution changed.
    private func restyleImages() {
        guard let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
              rendering.utf16Length == storage.length, !textView.hasMarkedText()
        else { return }
        let ranges = StyleApplier.imageRanges(in: rendering)
        guard !ranges.isEmpty else { return }
        applier.apply(rendering, revealed: RevealedLines(currentRevealedLines()), ranges: ranges, to: storage)
        relayOutViewport()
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
        guard let storage = textView.textStorage, let rendering = applier.rendering, rendering.version == version,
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

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            indicator.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            indicator.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12),
            indicator.widthAnchor.constraint(equalToConstant: SaveIndicatorView.diameter),
            indicator.heightAnchor.constraint(equalToConstant: SaveIndicatorView.diameter),
            noticeLabel.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            noticeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            noticeLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
        self.view = view
        showTheme()
        showSession()
    }

    /// Puts the session's text and notice on the page.
    func showSession() {
        textView.session = session
        applier.reset()
        needsFullApply = true
        pendingEdits = nil
        textView.string = session.text
        if let storage = textView.textStorage, storage.length > 0 {
            storage.setAttributes(applier.theme.base, range: NSRange(location: 0, length: storage.length))
        }
        textView.isEditable = !session.isReadOnly
        textView.isSelectable = session.notice?.hidesText != true
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.undoManager?.removeAllActions(withTarget: textView)
        scrollView.isHidden = session.notice?.hidesText == true
        noticeLabel.stringValue = session.notice?.text ?? ""
        noticeLabel.isHidden = session.notice == nil
        indicator.isEdited = session.isEdited
    }

    /// Changes the theme, variant, scale or contrast, and restyles the whole note.
    func setTheme(_ theme: ThemeAttributes) {
        applier.theme = theme
        showTheme()
        appliedColumn = nil
        view.needsLayout = true
        renderAll()
    }

    private func showTheme() {
        let theme = applier.theme
        // Scrollers and the find bar follow the paper.
        view.appearance = NSAppearance(named: theme.variant == .night ? .darkAqua : .aqua)
        scrollView.backgroundColor = theme.paper
        textView.backgroundColor = theme.paper
        textView.insertionPointColor = theme.ink
        textView.typingAttributes = theme.base
        noticeLabel.textColor = theme.muted
        indicator.color = theme.muted
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        layoutColumn()
    }

    /// Centres a column of at most 72 digit widths, with at least 48 points on each side. Applied only when it
    /// changes: a new inset lays out the whole note again.
    private func layoutColumn() {
        let top = view.safeAreaInsets.top
        if appliedTopInset != top {
            appliedTopInset = top
            scrollView.contentInsets = NSEdgeInsets(top: top, left: 0, bottom: Self.bottomSpace, right: 0)
        }
        let width = scrollView.contentSize.width
        let digit = ("0" as NSString).size(withAttributes: [.font: applier.theme.bodyFont]).width
        let column = max(80, min((Self.columnCharacters * digit).rounded(), width - 2 * Self.minimumMargin))
        let inset = max(0, ((width - column) / 2).rounded(.down))
        let scale = view.window?.backingScaleFactor ?? 2
        if applier.pixelScale != scale {
            applier.pixelScale = scale
            restyleImages()
        }
        if let appliedColumn, appliedColumn.width == column, appliedColumn.inset == inset { return }
        appliedColumn = (column, inset)
        textView.textContainerInset = NSSize(width: inset, height: Self.topInset)
        textView.textContainer?.size = NSSize(width: column, height: CGFloat.greatestFiniteMagnitude)
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let textWidth = max(1, column - 2 * padding)
        if applier.columnWidth != textWidth {
            applier.columnWidth = textWidth
            restyleImages()
        }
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
            hidesHeadingMarkers: applier.theme.theme.typography.hidesHeadingMarkers)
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
        guard !textView.hasMarkedText() else {
            renderingWaitsForMarkedText = true
            return
        }
        let revealedRanges = currentRevealedLines()
        let revealed = RevealedLines(revealedRanges)
        var ranges: [UTF16Range] = []
        if needsFullApply || applier.rendering == nil {
            ranges = [UTF16Range(location: 0, length: storage.length)]
        } else if let old = applier.rendering {
            ranges = changedRanges(from: old, to: rendering, revealed: revealed)
            // Markers and images that the selection revealed or hid since the last pass.
            ranges += StyleApplier.revealChanges(in: rendering, from: RevealedLines(appliedRevealed), to: revealed)
            let loaded = loadedImagePaths
            if !loaded.isEmpty { ranges += StyleApplier.imageRanges(in: rendering) { loaded.contains($0) } }
        }
        loadedImagePaths = []
        let clock = ContinuousClock()
        let start = clock.now
        applier.apply(rendering, revealed: revealed, ranges: ranges, to: storage)
        PerfProbe.shared?.recordApply(clock.now - start)
        needsFullApply = false
        pendingEdits = nil
        appliedRevealed = revealedRanges
        textView.typingAttributes = applier.typingAttributes(at: textView.selectedRange().location, in: storage, version: version)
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
        let text = textView.string as NSString
        return textView.selectedRanges.map { value in
            let range = value.rangeValue
            let clamped = NSRange(location: min(range.location, text.length),
                                  length: min(range.length, text.length - min(range.location, text.length)))
            return UTF16Range(text.lineRange(for: clamped))
        }
    }

    // MARK: - NSTextStorageDelegate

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
        let moved = pendingEdits?.adjusted(forEdit: edited, delta: delta)
        pendingEdits = moved?.union(edited) ?? edited
        appliedRevealed = appliedRevealed.map { $0.adjusted(forEdit: edited, delta: delta) }
        requestRendering()
    }

    // MARK: - NSTextViewDelegate

    /// Markup shows where the selection is: markers whose element touches a selected line are restyled at once
    /// when the applied rendering still matches the text; otherwise the pending rendering does it.
    /// Typing attributes follow the caret at once, even while a rendering is pending, so text typed after hidden
    /// markup never takes the hidden style.
    func textViewDidChangeSelection(_ notification: Notification) {
        guard let storage = textView.textStorage, !textView.hasMarkedText() else { return }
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
            applier.apply(rendering, revealed: revealed, ranges: changed, to: storage)
        }
    }
}
