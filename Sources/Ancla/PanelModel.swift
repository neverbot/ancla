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
            FontRegistry.font(typography.body, weight: weight, italic: false, size: CGFloat(size))
        }
        func font(_ weight: FontWeight, _ size: Double) -> Font { Font(platformFont(weight, size) as CTFont) }
        self.type = type
        nameFont = platformFont(.regular, type.size)
        currentFont = platformFont(.semibold, type.size)
        name = Font(nameFont as CTFont)
        current = Font(currentFont as CTFont)
        small = font(.regular, type.smallSize)
        header = font(.semibold, type.headerSize)
    }
}

/// What the side panels of one window show, and whether they are open. Whether a panel is pinned is shared by
/// every window and kept in the preferences.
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
        leftVisible = preferences.leftPanelPinned
        rightVisible = preferences.rightPanelPinned
        expandAncestors()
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

    func setVisible(_ side: PanelSide, _ visible: Bool) {
        switch side {
        case .left:
            leftVisible = visible
        case .right:
            rightVisible = visible
        }
    }

    func setIndex(_ index: RepositoryIndex?) {
        self.index = index
        if index == nil, backlinksRead { backlinksRead = false }
        let built = index.map { FolderTree.build($0.snapshot) } ?? []
        if built != tree { tree = built }
        updateBacklinks()
        onRowsChange?()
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
}
