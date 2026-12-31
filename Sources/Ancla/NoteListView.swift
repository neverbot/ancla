import AnclaEditor
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The folder's notes in their folders, and with the setting for every file, the other folders and files. Notes are
/// in ink; folders in the muted colour; other files, and folders shown only because every file shows, in a fainter
/// muted. A click on a note shows it (⌘-click: in a new window); a click on another file selects it and gives the
/// list the keyboard (↑ and ↓ select, Return opens, Escape ends), and a double click opens it outside the app
/// (`PanelHostingView`); a click on a folder opens or closes it. The window's own note is marked across the row; the
/// selected row is marked and outlined. A secondary click opens the row's menu
/// (`PanelHostingView`), and the row it targets is outlined while the menu shows; a row being renamed hides its name
/// under the field that edits it. A row dragged onto a folder, or onto the list outside the rows for the root, moves
/// there; the folder it would land in is outlined, and a closed folder opens when the drag rests on it. Whenever the
/// window's note changes (a link, Back, Forward, quick open) the list scrolls to show its row.
struct NoteListView: View {
    let model: PanelModel

    static let currentCornerRadius: CGFloat = 4

    /// The share of the muted colour that secondary rows keep, higher with Increase Contrast.
    static func secondaryOpacity(increasedContrast: Bool) -> Double { increasedContrast ? 0.75 : 0.6 }

    var body: some View {
        let colors = model.colors
        let fonts = model.fonts
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.rows, id: \.node.path) { row in
                        rowView(row, colors: colors, fonts: fonts)
                    }
                }
            }
            .onAppear { reveal(model.current, proxy) }
            .onChange(of: model.current) { _, current in reveal(current, proxy) }
            .onChange(of: model.selected) { _, selected in reveal(selected ?? "", proxy) }
        }
        .scrollIndicators(.automatic)
        .overlay(model.dropFolder == ""
            ? RoundedRectangle(cornerRadius: Self.currentCornerRadius).strokeBorder(colors.ink, lineWidth: 1.5)
                .padding(-6)
                .allowsHitTesting(false)
            : nil)
        .onDrop(of: [NoteListDrag.type], delegate: NoteListDropDelegate(model: model, row: ""))
        .panelToolTipList()
    }

    /// Scrolls the least needed for the window's note to show whole, once its folders have opened.
    private func reveal(_ path: String, _ proxy: ScrollViewProxy) {
        guard !path.isEmpty else { return }
        Task { @MainActor in proxy.scrollTo(path, anchor: nil) }
    }

    private func rowView(_ row: FolderTree.Row, colors: PanelColors, fonts: PanelFonts) -> some View {
        let node = row.node
        let type = fonts.type
        let isOpen = model.expanded.contains(node.path)
        let isCurrent = node.isNote && node.path == model.current
        let isSelected = model.selected == node.path
        let isMarked = model.marked == node.path || isSelected
        let isRenaming = model.renaming == node.path
        let isDropTarget = node.isFolder && model.dropFolder == node.path
        let faint = colors.muted.opacity(Self.secondaryOpacity(
            increasedContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast))
        let plainColor = node.isSecondary ? faint : colors.muted
        return HStack(spacing: 0) {
            Group {
                if node.isFolder {
                    Image(systemName: "chevron.right")
                        .font(.system(size: CGFloat(type.chevronSize), weight: .semibold))
                        .foregroundStyle(plainColor)
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                }
            }
            .frame(width: CGFloat(type.chevronWidth), alignment: .center)
            Text(verbatim: node.name)
                .font(isCurrent ? fonts.current : fonts.name)
                .foregroundStyle(node.isNote ? colors.ink : plainColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .opacity(isRenaming ? 0 : 1)
                .panelRowLabel(node.path)
                // A name that ends in an ellipsis shows its whole path while the pointer rests on it.
                .panelToolTip(
                    node.path, whenTruncating: node.name, font: isCurrent ? fonts.currentFont : fonts.nameFont)
            Spacer(minLength: 4)
        }
        .padding(.leading, CGFloat(row.depth) * CGFloat(type.indent))
        .frame(height: CGFloat(type.rowHeight))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isCurrent || isDropTarget || isSelected
            ? RoundedRectangle(cornerRadius: Self.currentCornerRadius).fill(colors.code) : nil)
        .overlay(isDropTarget || isMarked
            ? RoundedRectangle(cornerRadius: Self.currentCornerRadius)
                .strokeBorder(isDropTarget ? colors.ink : colors.muted, lineWidth: 1.5)
            : nil)
        .panelRow(node.path, isFolder: node.isFolder)
        .contentShape(Rectangle())
        .onDrag {
            model.dragging = node.path
            return NoteListDrag.provider(for: node.path)
        }
        .onDrop(of: [NoteListDrag.type], delegate: NoteListDropDelegate(model: model, row: node.path))
        .onTapGesture {
            // A double click on a file opens it from the hosting view's mouse-down; each click lands here as one.
            switch NoteListClick.action(for: node.kind, clickCount: 1) {
            case .toggleFolder:
                let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                withAnimation(animated ? .easeOut(duration: 0.15) : nil) { model.toggleFolder(node.path) }
                model.onInteraction?()
            case .openNote:
                model.onOpen?(node.path, nil, NSEvent.modifierFlags.contains(.command))
                model.onInteraction?()
            case .select:
                model.select(node.path)
            case .openFile:
                model.onOpenFile?(node.path)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: node.name))
        .accessibilityAddTraits(isCurrent || isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityValue(node.isFolder ? (isOpen ? String(localized: "Expanded") : String(localized: "Collapsed")) : "")
        .accessibilityAction(.showMenu) { model.onShowMenu?(node.path) }
    }
}

/// What a note-list drag carries: the item's path, for this app only.
enum NoteListDrag {
    static let type = UTType(exportedAs: "com.neverbot.ancla.note-list-item", conformingTo: .data)

    static func provider(for path: String) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { done in
            done(Data(path.utf8), nil)
            return nil
        }
        return provider
    }
}

/// Drops on a note-list row, or on the list outside its rows when `row` is `""`. The moved item is read from the
/// drag itself, so a drag that ended elsewhere leaves nothing behind.
struct NoteListDropDelegate: DropDelegate {
    let model: PanelModel
    let row: String

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [NoteListDrag.type])
    }

    func dropEntered(info: DropInfo) {
        model.dragEntered(row)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: model.dropFolder(for: row) == nil ? .forbidden : .move)
    }

    func dropExited(info: DropInfo) {
        model.dragExited(row)
    }

    func performDrop(info: DropInfo) -> Bool {
        let folder = model.dropFolder(for: row)
        model.dragEnded()
        guard let folder, let provider = info.itemProviders(for: [NoteListDrag.type]).first else { return false }
        let model = model
        _ = provider.loadDataRepresentation(forTypeIdentifier: NoteListDrag.type.identifier) { data, _ in
            guard let data, let path = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in model.onMove?(path, folder) }
        }
        return true
    }
}
