import AppKit
import SwiftUI

/// The Settings window: one for the app, created when first shown and kept while the app runs.
@MainActor
final class SettingsWindowController: NSWindowController {
    init(workspace: Workspace) {
        let hosting = NSHostingController(
            rootView: SettingsView(preferences: workspace.preferences, workspace: workspace))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 280), styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.title = String(localized: "Settings")
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
