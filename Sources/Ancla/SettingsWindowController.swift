import AnclaEditor
import AppKit
import SwiftUI

/// The Settings window: one for the app, created when first shown and kept while the app runs. A toolbar switches
/// between the panes; the window takes each pane's height, keeps one width, and reopens on the pane shown last.
@MainActor
final class SettingsWindowController: NSWindowController {
    private let tabs: SettingsTabController
    private let preferences: Preferences

    init(workspace: Workspace) {
        let present = Presenter()
        preferences = workspace.preferences
        tabs = SettingsTabController(preferences: workspace.preferences)
        // Adding the first pane selects it, which records it as the pane shown last.
        let remembered = workspace.preferences.settingsPane
        for pane in SettingsPane.shown {
            let hosting = NSHostingController(
                rootView: pane.view(
                    workspace: workspace,
                    present: { [weak workspace] kind in workspace?.present(kind, on: present.window) }))
            // Sizes the window through preferredContentSizeDidChange(for:), height only.
            hosting.sizingOptions = [.preferredContentSize]
            hosting.title = pane.title
            let item = NSTabViewItem(viewController: hosting)
            item.identifier = pane.rawValue
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 280), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.toolbarStyle = .preference
        window.contentViewController = tabs
        window.isReleasedWhenClosed = false
        super.init(window: window)
        present.window = window
        preferences.settingsPane = remembered
        tabs.select(remembered)
        window.title = tabs.tabViewItems.indices.contains(tabs.selectedTabViewItemIndex)
            ? tabs.tabViewItems[tabs.selectedTabViewItemIndex].label : ""
        tabs.fitWindow(animated: false)
        SnapshotMode.center(window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Shows the pane shown last. A window that opens has no control in focus: AppKit would otherwise give focus to
    /// the first control of the key view loop, since the window has no initial first responder. Tab moves focus in.
    override func showWindow(_ sender: Any?) {
        let opens = window?.isVisible != true
        if opens {
            tabs.select(preferences.settingsPane)
            tabs.fitWindow(animated: false)
        }
        super.showWindow(sender)
        if opens { window?.makeFirstResponder(nil) }
    }

    /// The pane on screen.
    var pane: SettingsPane? {
        let index = tabs.selectedTabViewItemIndex
        guard tabs.tabViewItems.indices.contains(index) else { return nil }
        return (tabs.tabViewItems[index].identifier as? String).flatMap(SettingsPane.init(rawValue:))
    }

    func select(_ pane: SettingsPane) {
        tabs.select(pane.rawValue)
    }
}

/// The panes, as toolbar items. Resizes the window to the pane shown, keeping its top edge where it is.
@MainActor
private final class SettingsTabController: NSTabViewController {
    private let preferences: Preferences

    init(preferences: Preferences) {
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
        tabStyle = .toolbar
        transitionOptions = [.crossfade, .allowUserInteraction]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Selects the pane named `name`; the first one when no pane has that name.
    func select(_ name: String?) {
        let index = tabViewItems.firstIndex { ($0.identifier as? String) == name } ?? 0
        if index != selectedTabViewItemIndex { selectedTabViewItemIndex = index }
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        preferences.settingsPane = tabViewItem?.identifier as? String
        // The window is titled with the pane, as the toolbar item reads.
        view.window?.title = tabViewItem?.label ?? ""
        fitWindow(animated: view.window?.isVisible == true)
        // A pane that comes in has no control in focus, as the window when it opens.
        view.window?.makeFirstResponder(nil)
    }

    override func preferredContentSizeDidChange(for viewController: NSViewController) {
        guard selectedViewController === viewController else { return }
        fitWindow(animated: false)
    }

    private var selectedViewController: NSViewController? {
        tabViewItems.indices.contains(selectedTabViewItemIndex) ? tabViewItems[selectedTabViewItemIndex].viewController : nil
    }

    /// Gives the window's content the selected pane's size.
    func fitWindow(animated: Bool) {
        guard let window = view.window, let content = window.contentView, let pane = selectedViewController else { return }
        var size = pane.preferredContentSize
        if size.width == 0 || size.height == 0 { size = pane.view.fittingSize }
        guard size.width > 0, size.height > 0 else { return }
        let current = content.frame.size
        guard size != current else { return }
        var frame = window.frame
        frame.size.width += size.width - current.width
        frame.size.height += size.height - current.height
        frame.origin.y = window.frame.maxY - frame.height
        window.setFrame(frame, display: true, animate: animated)
    }
}

/// The window Settings' sheets attach to, known once the window exists.
@MainActor
private final class Presenter {
    weak var window: NSWindow?
}
