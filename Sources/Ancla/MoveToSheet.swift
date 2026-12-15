import AnclaEditor
import AppKit

/// The sheet of Move to…: the folders an item can move to, the root first, each under the folder holding it. Typing
/// in the field keeps the folders whose path holds the text; the arrow keys pick a folder while the field keeps the
/// keyboard. Return or a double click moves the item, Escape closes the sheet.
@MainActor
final class MoveToSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    /// A folder the item can go to, as the list shows it.
    struct Destination: Equatable {
        let path: String
        let name: String
        let depth: Int
    }

    var onChoose: (@MainActor (String) -> Void)?

    let panel: NSPanel
    private let moving: String
    private let rootName: String
    private let all: [Destination]
    private var shown: [Destination] = []
    private let field = NSSearchField()
    private let table = NSTableView()
    private let moveButton: NSButton
    /// Keeps the sheet alive while it shows.
    private var retained: MoveToSheet?

    init(moving path: String, shownName: String, rootName: String, folders: [FolderTree.Row]) {
        moving = path
        self.rootName = rootName
        all = [Destination(path: "", name: rootName, depth: 0)]
            + folders.map { Destination(path: $0.node.path, name: $0.node.name, depth: $0.depth + 1) }
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 420), styleMask: [.titled, .resizable],
            backing: .buffered, defer: true)
        moveButton = NSButton(title: String(localized: "Move"), target: nil, action: nil)
        super.init()
        build(title: String(format: String(localized: "Move “%@” to:"), shownName))
        refilter()
    }

    private func build(title: String) {
        panel.minSize = NSSize(width: 320, height: 300)
        let content = NSView()
        panel.contentView = content

        let label = NSTextField(labelWithString: title)
        label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        field.placeholderString = String(localized: "Filter Folders")
        field.setAccessibilityLabel(String(localized: "Filter Folders"))
        field.delegate = self
        field.sendsSearchStringImmediately = true

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("folder"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 22
        table.allowsEmptySelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.setAccessibilityLabel(String(localized: "Folders"))
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        table.sizeLastColumnToFit()

        let cancel = NSButton(title: String(localized: "Cancel"), target: self, action: #selector(cancel(_:)))
        cancel.keyEquivalent = "\u{1b}"
        moveButton.target = self
        moveButton.action = #selector(choose(_:))
        moveButton.keyEquivalent = "\r"

        for view in [label, field, scroll, cancel, moveButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            label.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            field.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 12),
            field.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            field.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            moveButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 16),
            moveButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            moveButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            moveButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
            cancel.centerYAnchor.constraint(equalTo: moveButton.centerYAnchor),
            cancel.trailingAnchor.constraint(equalTo: moveButton.leadingAnchor, constant: -10),
            cancel.widthAnchor.constraint(greaterThanOrEqualToConstant: 80),
        ])
        panel.initialFirstResponder = field
    }

    func begin(on window: NSWindow) {
        retained = self
        window.makeKeyAndOrderFront(nil)
        window.beginSheet(panel) { [weak self] _ in
            MainActor.assumeIsolated { self?.retained = nil }
        }
        panel.makeFirstResponder(field)
    }

    /// The folders that show for the text typed, the first one selected.
    private func refilter() {
        let filter = field.stringValue
        let kept = Set(NoteMove.destinations(
            moving: moving, among: all.map(\.path), filter: filter, rootName: rootName))
        shown = all.filter { kept.contains($0.path) }
        table.reloadData()
        if !shown.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        updateButton()
    }

    private func updateButton() {
        moveButton.isEnabled = table.selectedRow >= 0
    }

    /// The folders show indented under their parents; while filtering they show their whole paths.
    private func text(for destination: Destination) -> String {
        if destination.path.isEmpty || field.stringValue.isEmpty { return destination.name }
        return destination.path
    }

    // MARK: - Table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let destination = shown[row]
        let identifier = NSUserInterfaceItemIdentifier("folder-cell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = identifier
            let image = NSImageView()
            let label = NSTextField(labelWithString: "")
            label.lineBreakMode = .byTruncatingMiddle
            for view in [image, label] as [NSView] {
                view.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(view)
            }
            cell.imageView = image
            cell.textField = label
            return cell
        }()
        let indent = field.stringValue.isEmpty ? CGFloat(destination.depth) * 16 : 0
        cell.constraints.forEach { cell.removeConstraint($0) }
        if let image = cell.imageView, let label = cell.textField {
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2 + indent),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        let symbol = destination.path.isEmpty ? "folder.fill" : "folder"
        cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        cell.textField?.stringValue = text(for: destination)
        cell.setAccessibilityLabel(destination.path.isEmpty ? destination.name : destination.path)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateButton()
    }

    // MARK: - Field

    func controlTextDidChange(_ notification: Notification) {
        refilter()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)):
            select(offset: 1)
        case #selector(NSResponder.moveUp(_:)):
            select(offset: -1)
        case #selector(NSResponder.insertNewline(_:)):
            choose(nil)
        case #selector(NSResponder.cancelOperation(_:)):
            cancel(nil)
        default:
            return false
        }
        return true
    }

    private func select(offset: Int) {
        guard !shown.isEmpty else { return }
        let row = min(max(table.selectedRow + offset, 0), shown.count - 1)
        table.selectRowIndexes([row], byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    // MARK: - Buttons

    @objc private func doubleClicked() {
        guard table.clickedRow >= 0 else { return }
        choose(nil)
    }

    @objc private func choose(_ sender: Any?) {
        let row = table.selectedRow
        guard row >= 0, row < shown.count else { return NSSound.beep() }
        let folder = shown[row].path
        close()
        onChoose?(folder)
    }

    @objc private func cancel(_ sender: Any?) {
        close()
    }

    private func close() {
        panel.sheetParent?.endSheet(panel)
    }
}
