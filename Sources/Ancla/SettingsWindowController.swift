import AppKit
import SwiftUI

/// The Settings window: one for the app, created when first shown and kept while the app runs.
@MainActor
final class SettingsWindowController: NSWindowController {
    init(workspace: Workspace) {
        let present = Presenter()
        let hosting = NSHostingController(
            rootView: SettingsView(
                preferences: workspace.preferences, workspace: workspace,
                present: { [weak workspace] kind in workspace?.present(kind, on: present.window) }))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 280), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.title = String(localized: "Settings")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        present.window = window
        SnapshotMode.center(window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}

/// The window Settings' sheets attach to, known once the window exists.
@MainActor
private final class Presenter {
    weak var window: NSWindow?
}
