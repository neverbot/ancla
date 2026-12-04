import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var window: NSWindow?

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = MainMenu.build(target: self)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        showWindow()
        NSApp.activate()
        SnapshotMode.runIfRequested()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        .terminateNow
    }

    private func showWindow() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Ancla"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
    }

    // MARK: - Menu actions

    @objc func showSettings(_ sender: Any?) {}
    @objc func openFolder(_ sender: Any?) {}
    @objc func quickOpen(_ sender: Any?) {}
    @objc func saveNote(_ sender: Any?) {}
    @objc func toggleNoteList(_ sender: Any?) {}
    @objc func toggleBacklinks(_ sender: Any?) {}
    @objc func actualSize(_ sender: Any?) {}
    @objc func makeTextBigger(_ sender: Any?) {}
    @objc func makeTextSmaller(_ sender: Any?) {}
    @objc func goBack(_ sender: Any?) {}
    @objc func goForward(_ sender: Any?) {}

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(showSettings(_:)), #selector(openFolder(_:)), #selector(quickOpen(_:)),
            #selector(saveNote(_:)), #selector(toggleNoteList(_:)), #selector(toggleBacklinks(_:)),
            #selector(actualSize(_:)), #selector(makeTextBigger(_:)), #selector(makeTextSmaller(_:)),
            #selector(goBack(_:)), #selector(goForward(_:)):
            return false
        default:
            return true
        }
    }
}
