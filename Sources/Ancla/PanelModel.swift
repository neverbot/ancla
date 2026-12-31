import AnclaCore
import AnclaEditor
import AppKit
import Observation
import SwiftUI

/// The two side panels of a note window.
enum PanelSide: Sendable {
    /// The note list.
    case left
    /// The backlinks.
    case right
}

/// The theme's colours as the panels use them.
struct PanelColors: Equatable {
    let ink, muted, code: Color
    let night: Bool

    @MainActor
    init(_ theme: ThemeAttributes) {
        ink = Color(nsColor: theme.ink)
        muted = Color(nsColor: theme.muted)
        code = Color(nsColor: theme.code)
        night = theme.variant == .night
    }
}

/// The theme's body family at the panels' sizes.
struct PanelFonts: Equatable {
    let type: PanelType
    /// Note and folder names.
    let name: Font
    /// The open note's name in the note list.
    let current: Font
    /// Backlink snippets and notices.
    let small: Font
    /// Matched text in search results.
    let smallStrong: Font
    /// Panel headers.
    let header: Font
    /// The fonts of `name` and `current`, to measure names with.
    let nameFont: NSFont
    let currentFont: NSFont

    @MainActor
    init(_ theme: ThemeAttributes) {
        let typography = theme.theme.typography
        let type = PanelType(bodySize: typography.bodySize, scale: theme.scale)
        func platformFont(_ weight: FontWeight, _ size: Double) -> NSFont {
            FontRegistry.font(typography.panel, weight: weight, italic: false, size: CGFloat(size))
        }
        func font(_ weight: FontWeight, _ size: Double) -> Font { Font(platformFont(weight, size) as CTFont) }
        self.type = type
        nameFont = platformFont(.regular, type.size)
        currentFont = platformFont(.semibold, type.size)
        name = Font(nameFont as CTFont)
        current = Font(currentFont as CTFont)
        small = font(.regular, type.smallSize)
        smallStrong = font(.semibold, type.smallSize)
        header = font(.semibold, type.headerSize)
    }
}

/// What the side panels of one window show, and whether they are open. Whether a panel is pinned, and whether it was
/// left open, is shared by every window and kept in the preferences.
@Observable @MainActor
final class PanelModel {
    var leftVisible = false
    var rightVisible = false
    /// Paths of the open folders in the note list.
    var expanded: Set<String> = []
    /// The note the window shows.
    private(set) var current: String
    private(set) var tree: [FolderNode] = []
    private(set) var backlinks: [BacklinkGroup] = []
    /// The backlinks of the window's note are read from the folder's index.
    private(set) var backlinksRead = false
    var colors: PanelColors
    var fonts: PanelFonts
    /// The note-list row outlined: the one a menu shows for, or an item just made.
    var marked: String?
    /// The note-list row chosen by a click on a file, or by the arrow keys after one, while the list holds the
    /// keyboard; nil when the text has it.
    var selected: String?
    /// The note-list row whose name is being edited in place.
    var renaming: String?
    /// The note-list row a drag is over, nil when none; see `dropFolder`.
    var dropRow: String?
    /// True while a drag is over the note list outside its rows.
    var dropOnList = false
    /// Room above each panel's header, so the left one starts below the window buttons.
    var leftTopPadding: CGFloat = 38
    var rightTopPadding: CGFloat = 14

    @ObservationIgnored let preferences: Preferences
    @ObservationIgnored private var index: RepositoryIndex?
    /// The folder's files, where backlinks read the lines around their links.
    @ObservationIgnored let files: RepositoryFiles
    /// Reads the backlinks of the window's note; replaced, and the previous one cancelled, by every change.
    @ObservationIgnored private var backlinksTask: Task<Void, Never>?
    /// Bumped by every change the backlinks follow, so a read that finishes late is dropped.
    @ObservationIgnored private var backlinksGeneration = 0

    /// A note was clicked in a panel: its path, the line to show (nil for the top) and whether ⌘ was held.
    @ObservationIgnored var onOpen: ((String, Int?, Bool) -> Void)?
    /// A file that is not a note was opened from the note list (double click or Return): its path.
    @ObservationIgnored var onOpenFile: ((String) -> Void)?
    /// A note-list row was selected: the list takes the keyboard.
    @ObservationIgnored var onSelect: (() -> Void)?
    /// A pinned panel was resized by dragging its edge; its width is already in the preferences.
    @ObservationIgnored var onResize: ((PanelSide) -> Void)?
    /// The pin button of a panel was clicked.
    @ObservationIgnored var onTogglePin: ((PanelSide) -> Void)?
    /// Something in a panel was clicked; the text keeps the keyboard.
    @ObservationIgnored var onInteraction: (() -> Void)?
    /// A note-list row was clicked with the secondary button: its menu, nil for none.
    @ObservationIgnored var onMenu: ((FolderNode) -> NSMenu?)?
    /// An item just made, whose name is edited in place once its row shows.
    @ObservationIgnored var pendingRename: String?
    /// The path of the note-list item being dragged, from the start of its drag.
    @ObservationIgnored var dragging: String?
    /// An item was dropped on a folder of the note list: its path and the folder, `""` for the root.
    @ObservationIgnored var onMove: ((String, String) -> Void)?
    /// Opens a folder the drag rests on; bumped by every row the drag enters.
    @ObservationIgnored private var springGeneration = 0
    /// VoiceOver asked for the menu of the note-list row at this path.
    @ObservationIgnored var onShowMenu: ((String) -> Void)?
    /// The note list's rows changed after the folder's index was built again.
    @ObservationIgnored var onRowsChange: (() -> Void)?
    /// A panel's rows moved, appeared or changed their names: their tool tips, in the panel's hosting view.
    @ObservationIgnored var onToolTips: ((PanelSide, PanelToolTips) -> Void)?

    init(current: String, files: RepositoryFiles, preferences: Preferences, theme: ThemeAttributes) {
        self.current = current
        self.files = files
        self.preferences = preferences
        colors = PanelColors(theme)
        fonts = PanelFonts(theme)
        leftVisible = preferences.leftPanelOpensOpen
        rightVisible = preferences.rightPanelOpensOpen
        expandAncestors()
        followAllFilesSetting()
    }

    func isPinned(_ side: PanelSide) -> Bool {
        side == .left ? preferences.leftPanelPinned : preferences.rightPanelPinned
    }

    /// The panel's width, shared by every window and kept in the preferences.
    func width(_ side: PanelSide) -> CGFloat {
        CGFloat(side == .left ? preferences.leftPanelWidth : preferences.rightPanelWidth)
    }

    func setWidth(_ side: PanelSide, _ width: CGFloat) {
        switch side {
        case .left: preferences.leftPanelWidth = Double(width)
        case .right: preferences.rightPanelWidth = Double(width)
        }
    }

    func isVisible(_ side: PanelSide) -> Bool {
        side == .left ? leftVisible : rightVisible
    }

    /// Opens or closes a panel. The user opening or closing it is remembered for the windows opened next; a floating
    /// panel hidden because typing resumed or the page was clicked (`remembered` false) is not.
    func setVisible(_ side: PanelSide, _ visible: Bool, remembered: Bool = true) {
        switch side {
        case .left:
            leftVisible = visible
            if remembered { preferences.leftPanelOpen = visible }
        case .right:
            rightVisible = visible
            if remembered { preferences.rightPanelOpen = visible }
        }
    }

    func setIndex(_ index: RepositoryIndex?) {
        self.index = index
        if index == nil, backlinksRead { backlinksRead = false }
        buildTree()
        updateBacklinks()
        updateTags()
        if searching, searchQuery != nil { runSearch(delayed: false, refreshing: true) }
        onRowsChange?()
    }

    /// Lists the folder's index as the note list, with every file when the setting asks for it.
    private func buildTree() {
        let all = preferences.noteListShowsAllFiles
        let built = index.map { FolderTree.build($0.snapshot, showingAllFiles: all) } ?? []
        if built != tree { tree = built }
        // A selected row that is gone gives the keyboard back to the text.
        if let selected, node(selected) == nil {
            self.selected = nil
            onInteraction?()
        }
    }

    /// Lists the note list again whenever the setting for every file changes. Re-armed after each change:
    /// observation reports one change and stops.
    private func followAllFilesSetting() {
        withObservationTracking {
            _ = preferences.noteListShowsAllFiles
        } onChange: { [weak self] in
            // Called before the new value is stored.
            Task { @MainActor in
                guard let self else { return }
                self.buildTree()
                self.onRowsChange?()
                self.followAllFilesSetting()
            }
        }
    }

    /// The node at `path` in the note list, shown or inside a closed folder.
    func node(_ path: String) -> FolderNode? {
        var stack = tree
        while let node = stack.popLast() {
            if node.path == path { return node }
            if node.isFolder, path.hasPrefix(node.path + "/") { stack.append(contentsOf: node.children) }
        }
        return nil
    }

    /// Keeps the open folders open under their new paths after a rename.
    func moveExpanded(_ moved: (String) -> String) {
        let wanted = Set(expanded.map(moved))
        if wanted != expanded { expanded = wanted }
    }

    /// Opens `folder` and the folders holding it, so the items inside it show.
    func expand(_ folder: String) {
        guard !folder.isEmpty else { return }
        let wanted = expanded.union(FolderTree.ancestors(of: folder + "/x")).union([folder])
        if wanted != expanded { expanded = wanted }
    }

    func setCurrent(_ path: String) {
        guard path != current else { return }
        current = path
        expandAncestors()
        updateBacklinks()
    }

    /// The note list rows as its folders are open now.
    var rows: [FolderTree.Row] { FolderTree.rows(tree, expanded: expanded) }

    /// Selects the note-list row at `path`; the list takes the keyboard.
    func select(_ path: String) {
        if selected != path { selected = path }
        onSelect?()
    }

    /// Answers a key pressed while the note list holds the keyboard; false when nothing is selected. Arrows select
    /// without opening; Return opens a note in the window (the keyboard goes back to the text), another file in its
    /// default app, and opens or closes a folder; Escape gives the keyboard back to the text.
    func handleListKey(_ key: NoteListKey) -> Bool {
        guard let selected else { return false }
        switch key {
        case .up, .down:
            if let next = NoteListSelection.moved(selected, by: key == .up ? -1 : 1, in: rows), next != selected {
                self.selected = next
            }
        case .open:
            guard let node = node(selected) else { return false }
            switch node.kind {
            case .folder: toggleFolder(node.path)
            case .note:
                onOpen?(node.path, nil, false)
                onInteraction?()
            case .file: onOpenFile?(node.path)
            }
        case .end:
            onInteraction?()
        }
        return true
    }

    /// A double click on the note-list row at `path`: opens it when it is a file; false otherwise.
    func doubleClick(_ path: String) -> Bool {
        guard let node = node(path), NoteListClick.action(for: node.kind, clickCount: 2) == .openFile else {
            return false
        }
        onOpenFile?(node.path)
        return true
    }

    func toggleFolder(_ path: String) {
        if expanded.contains(path) { expanded.remove(path) } else { expanded.insert(path) }
    }

    /// Opens the folders holding the window's note, so its row shows whenever the note list is open.
    private func expandAncestors() {
        let wanted = FolderTree.expanded(expanded, showing: current)
        if wanted != expanded { expanded = wanted }
    }

    func setTheme(_ theme: ThemeAttributes) {
        let colors = PanelColors(theme)
        let fonts = PanelFonts(theme)
        if colors != self.colors { self.colors = colors }
        if fonts != self.fonts { self.fonts = fonts }
    }

    /// Reads the backlinks of the window's note off the main thread: the index says where the links are, their
    /// sources' files give the lines around them. The shown ones stay until the new ones are read, unless the
    /// window shows another note.
    private func updateBacklinks() {
        backlinksTask?.cancel()
        backlinksGeneration += 1
        guard let index else {
            if !backlinks.isEmpty { backlinks = [] }
            return
        }
        let generation = backlinksGeneration
        let target = current
        if backlinksTarget != target {
            backlinksTarget = target
            if !backlinks.isEmpty { backlinks = [] }
            if backlinksRead { backlinksRead = false }
        }
        let files = files
        backlinksTask = Task.detached(priority: .userInitiated) { [weak self] in
            let built = BacklinkGroups.build(index, target: target, isCancelled: { Task.isCancelled }) { path in
                try files.read(path, maxSize: RepositoryIndex.defaultMaxFileSize)
            }
            guard let built else { return }
            await self?.finishBacklinks(built, generation: generation)
        }
    }

    /// The note whose backlinks `backlinks` holds or is being read.
    @ObservationIgnored private var backlinksTarget: String?

    private func finishBacklinks(_ built: [BacklinkGroup], generation: Int) {
        guard generation == backlinksGeneration else { return }
        backlinksTask = nil
        if built != backlinks { backlinks = built }
        if !backlinksRead { backlinksRead = true }
    }

    // MARK: - Dragging items

    /// How long a drag rests on a closed folder before it opens.
    static let springDelay: Duration = .milliseconds(700)

    /// The folder a drop on the row at `row` (`""` for the list outside its rows) moves the dragged item to: the
    /// folder itself, or the folder holding a note. Nil when the dragged item cannot go there.
    func dropFolder(for row: String) -> String? {
        let folder: String
        if row.isEmpty {
            folder = ""
        } else {
            guard let node = node(row) else { return nil }
            folder = node.isFolder ? row : ImagePlacement.parent(of: row)
        }
        if let dragging, NoteMove.problem(moving: dragging, to: folder) != nil { return nil }
        return folder
    }

    /// The folder the drag would drop into now, nil when none: the one under the pointer, or the root.
    var dropFolder: String? {
        if let dropRow { return dropFolder(for: dropRow) }
        return dropOnList ? dropFolder(for: "") : nil
    }

    func dragEntered(_ row: String) {
        guard !row.isEmpty else {
            dropOnList = true
            return
        }
        dropRow = row
        springGeneration += 1
        guard let node = node(row), node.isFolder, !expanded.contains(row) else { return }
        let generation = springGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.springDelay)
            guard let self, self.springGeneration == generation, self.dropRow == row else { return }
            let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            withAnimation(animated ? .easeOut(duration: 0.15) : nil) { self.expand(row) }
        }
    }

    func dragExited(_ row: String) {
        if row.isEmpty {
            dropOnList = false
        } else if dropRow == row {
            dropRow = nil
            springGeneration += 1
        }
    }

    func dragEnded() {
        dropRow = nil
        dropOnList = false
        dragging = nil
        springGeneration += 1
    }

    // MARK: - Searching

    /// How long typing must pause before a search starts.
    static let searchDelay: Duration = .milliseconds(250)
    /// The matches a note shows before a row that counts the rest.
    static let searchShownLimit = 20

    /// A match of the search results: the note and the match's position among its matches.
    struct SearchPick: Hashable {
        let path: String
        let index: Int
    }

    /// The left panel shows the search field, and the matches in place of the note list while it holds a query.
    private(set) var searching = false
    /// The text of the search field.
    private(set) var searchText = ""
    /// The notes holding the query, by path, as found so far.
    private(set) var searchResults: [SearchFileResult] = []
    /// Every note was searched for the query, or the search stopped at the most matches it keeps.
    private(set) var searchFinished = false
    /// The search stopped at the most matches it keeps.
    private(set) var searchCapped = false
    /// Notes whose matches all show.
    var searchExpanded: Set<String> = []
    /// The match chosen with the arrow keys; Return opens it.
    private(set) var searchSelection: SearchPick?

    /// The texts of notes with unsaved edits, by path: searched in place of their files.
    @ObservationIgnored var unsavedTexts: () -> [String: String] = { [:] }
    /// The search field's button was clicked: the search ends.
    @ObservationIgnored var onEndSearch: (() -> Void)?
    /// A match was chosen: its note, its range and whether it opens in a new window.
    @ObservationIgnored var onOpenMatch: ((String, UTF16Range, Bool) -> Void)?
    /// Waits for typing to pause, then starts the search; replaced by every change of the query.
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// Stops the search running now.
    @ObservationIgnored private var searchCancellation: IndexCancellation?
    /// Bumped by every new search, so results that arrive late are dropped.
    @ObservationIgnored private var searchGeneration = 0

    var searchQuery: SearchQuery? { SearchQuery(searchText) }

    func beginSearch() {
        if showingTags { showingTags = false }
        if !searching { searching = true }
    }

    /// Hides the search field and shows the note list again; the query is forgotten.
    func endSearch() {
        stopSearch()
        if searching { searching = false }
        if !searchText.isEmpty { searchText = "" }
        clearSearchResults()
    }

    /// The field's text changed: the search starts once typing pauses. A query of whitespace shows the note list.
    func setSearchText(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        runSearch(delayed: true, refreshing: false)
    }

    /// Searches again for the query, keeping the matches shown until the new ones are all found.
    func refreshSearch() {
        guard searching, searchQuery != nil else { return }
        runSearch(delayed: false, refreshing: true)
    }

    /// The matches that show, in order: each note's first `searchShownLimit`, or all of them for an expanded note.
    var shownSearchPicks: [SearchPick] {
        searchResults.flatMap { result in
            let count = searchExpanded.contains(result.path)
                ? result.matches.count : min(result.matches.count, Self.searchShownLimit)
            return (0..<count).map { SearchPick(path: result.path, index: $0) }
        }
    }

    /// Chooses the match `delta` places after the chosen one (before it when negative); the first or the last when
    /// none is chosen.
    func moveSearchSelection(by delta: Int) {
        let picks = shownSearchPicks
        guard !picks.isEmpty else { return }
        let next: Int
        if let searchSelection, let position = picks.firstIndex(of: searchSelection) {
            next = min(max(position + delta, 0), picks.count - 1)
        } else {
            next = delta >= 0 ? 0 : picks.count - 1
        }
        if picks[next] != searchSelection { searchSelection = picks[next] }
    }

    /// Opens the chosen match, or the first one when none is chosen. False when there is none.
    @discardableResult
    func openSearchSelection(newWindow: Bool) -> Bool {
        guard let pick = searchSelection ?? shownSearchPicks.first else { return false }
        openMatch(pick, newWindow: newWindow)
        return true
    }

    func openMatch(_ pick: SearchPick, newWindow: Bool) {
        guard let result = searchResults.first(where: { $0.path == pick.path }), pick.index < result.matches.count
        else { return }
        if searchSelection != pick { searchSelection = pick }
        onOpenMatch?(pick.path, result.matches[pick.index].range, newWindow)
    }

    func toggleSearchExpanded(_ path: String) {
        if searchExpanded.contains(path) { searchExpanded.remove(path) } else { searchExpanded.insert(path) }
    }

    private func stopSearch() {
        searchTask?.cancel()
        searchTask = nil
        searchCancellation?.cancel()
        searchCancellation = nil
        searchGeneration += 1
    }

    private func clearSearchResults() {
        if !searchResults.isEmpty { searchResults = [] }
        if searchFinished { searchFinished = false }
        if searchCapped { searchCapped = false }
        if !searchExpanded.isEmpty { searchExpanded = [] }
        if searchSelection != nil { searchSelection = nil }
    }

    /// Searches every note for the query off the main thread, after `searchDelay` when `delayed`. A new query shows
    /// its matches as they are found; `refreshing` keeps the matches shown until the search ends, then replaces them.
    private func runSearch(delayed: Bool, refreshing: Bool) {
        stopSearch()
        guard let query = searchQuery else {
            clearSearchResults()
            return
        }
        if !refreshing { clearSearchResults() }
        let generation = searchGeneration
        let cancellation = IndexCancellation()
        searchCancellation = cancellation
        searchTask = Task { [weak self] in
            if delayed {
                try? await Task.sleep(for: Self.searchDelay)
                if Task.isCancelled { return }
            }
            guard let self, generation == self.searchGeneration, let index = self.index else { return }
            let paths = index.snapshot.files.filter { LinkResolver.isMarkdown($0) }
            let texts = self.unsavedTexts()
            let files = self.files
            Task.detached(priority: .utility) { [weak self] in
                var gathered: [SearchFileResult] = []
                let finished = NoteSearch.search(
                    query, paths: paths, texts: texts, isCancelled: { cancellation.isCancelled },
                    read: { try files.read($0, maxSize: RepositoryIndex.defaultMaxFileSize) }
                ) { batch in
                    if refreshing {
                        gathered += batch
                    } else {
                        DispatchQueue.main.async {
                            MainActor.assumeIsolated { self?.addSearchResults(batch, generation: generation) }
                        }
                    }
                }
                guard finished else { return }
                let replacing = refreshing ? gathered : nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.finishSearch(replacing: replacing, generation: generation) }
                }
            }
        }
    }

    private func addSearchResults(_ batch: [SearchFileResult], generation: Int) {
        guard generation == searchGeneration else { return }
        searchResults += batch
    }

    private func finishSearch(replacing results: [SearchFileResult]?, generation: Int) {
        guard generation == searchGeneration else { return }
        searchCancellation = nil
        if let results, results != searchResults {
            searchResults = results
            let paths = Set(results.map(\.path))
            searchExpanded = searchExpanded.intersection(paths)
            if let selection = searchSelection, !shownSearchPicks.contains(selection) { searchSelection = nil }
        }
        let total = searchResults.reduce(0) { $0 + $1.matches.count }
        let capped = total >= SearchOptions.defaultMaxMatches
        if searchCapped != capped { searchCapped = capped }
        if !searchFinished { searchFinished = true }
    }

    // MARK: - Tags

    /// The left panel lists the tags in place of the note list.
    private(set) var showingTags = false
    /// Every tag of the folder's notes, with its count.
    private(set) var tags: [TagCount] = []
    /// The tag whose notes show, nil for the list of tags.
    private(set) var selectedTag: TagCount?
    /// The notes carrying `selectedTag`, in path order.
    private(set) var taggedNotes: [String] = []
    /// The tags button of the panel header was clicked.
    @ObservationIgnored var onToggleTags: (() -> Void)?
    /// The tags of the folder's index, read again whenever it changes.
    @ObservationIgnored private var tagIndex = TagIndex.empty

    /// The folder's index has been read, so the tags are known.
    private(set) var tagsRead = false

    /// Shows the tags in the left panel; a search ends.
    func showTags() {
        if searching { endSearch() }
        if !showingTags { showingTags = true }
    }

    /// Shows the note list in the left panel; the chosen tag is forgotten.
    func showNoteList() {
        if showingTags { showingTags = false }
        selectTag(nil)
    }

    /// Shows the notes carrying `tag`, or the list of tags for nil.
    func selectTag(_ tag: TagCount?) {
        if tag != selectedTag { selectedTag = tag }
        let notes = tag.map { tagIndex.notes(tagged: $0.name) } ?? []
        if notes != taggedNotes { taggedNotes = notes }
    }

    /// Goes back from a tag's notes to the list of tags. False when the list of tags already shows.
    @discardableResult
    func leaveTag() -> Bool {
        guard selectedTag != nil else { return false }
        selectTag(nil)
        return true
    }

    /// Reads the tags from the index; a chosen tag that no note carries any more goes back to the list.
    private func updateTags() {
        if tagsRead != (index != nil) { tagsRead = index != nil }
        let found = index?.tags ?? .empty
        guard found != tagIndex else { return }
        tagIndex = found
        if found.tags != tags { tags = found.tags }
        if let selectedTag {
            selectTag(found.tag(named: selectedTag.name))
        }
    }
}
