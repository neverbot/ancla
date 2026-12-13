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
    /// False until the folder's index is first built.
    private(set) var hasIndex = false
    var colors: PanelColors
    var fonts: PanelFonts
    /// The note-list row outlined: the one a menu shows for, or an item just made.
    var marked: String?
    /// The note-list row whose name is being edited in place.
    var renaming: String?
    /// Room above each panel's header, so the left one starts below the window buttons.
    var leftTopPadding: CGFloat = 38
    var rightTopPadding: CGFloat = 14

    @ObservationIgnored let preferences: Preferences
    @ObservationIgnored private var index: RepositoryIndex?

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
    /// VoiceOver asked for the menu of the note-list row at this path.
    @ObservationIgnored var onShowMenu: ((String) -> Void)?
    /// The note list's rows changed after the folder's index was built again.
    @ObservationIgnored var onRowsChange: (() -> Void)?
    /// A panel's rows moved, appeared or changed their names: their tool tips, in the panel's hosting view.
    @ObservationIgnored var onToolTips: ((PanelSide, PanelToolTips) -> Void)?

    init(current: String, preferences: Preferences, theme: ThemeAttributes) {
        self.current = current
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
        hasIndex = index != nil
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

    private func updateBacklinks() {
        let built = index.map { BacklinkGroups.build($0, target: current) } ?? []
        if built != backlinks { backlinks = built }
    }
}
