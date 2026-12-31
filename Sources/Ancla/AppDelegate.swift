import AnclaEditor
import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let workspace = Workspace(preferences: AppDelegate.makePreferences())

    /// The user's defaults; in snapshot mode a private domain emptied at each launch, so runs never depend on
    /// what the user saved.
    private static func makePreferences() -> Preferences {
        #if ANCLA_DEVELOPMENT
        guard SnapshotMode.isActive else { return Preferences() }
        let name = "com.neverbot.ancla.snapshot"
        let defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        return Preferences(defaults: defaults)
        #else
        return Preferences()
        #endif
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if ANCLA_DEVELOPMENT
        if SnapshotMode.isActive { SnapshotMode.turnOffWindowAnimations() }
        #endif
        FontRegistry.registerBundledFonts()
        FontRegistry.locateMathFonts()
        NSApp.setActivationPolicy(.regular)
        // One note per window: no window tabs and no tab items in the menus.
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = MainMenu.build(target: self)
        workspace.followLook()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        didFinishLaunching = true
        let handedOver = launchURLs
        launchURLs = []
        if SnapshotMode.isActive {
            workspace.showWelcome(.start)
        } else if let folder = handedOver.last(where: Workspace.isFolder) {
            // A folder handed over at launch opens in place of the one saved last time.
            workspace.openHandedOver(folder)
        } else {
            workspace.restore()
            if let item = handedOver.last { workspace.openHandedOver(item) }
        }
        // Snapshot and probe runs leave the keyboard with the app the person at the Mac is using.
        #if ANCLA_DEVELOPMENT
        let unattended = SnapshotMode.isActive || PerfProbe.isRequested
        #else
        let unattended = false
        #endif
        if !unattended { NSApp.activate() }
        #if ANCLA_DEVELOPMENT
        SnapshotMode.runIfRequested()
        #endif
    }

    private var didFinishLaunching = false
    /// Items handed over before launching finished, opened once it has.
    private var launchURLs: [URL] = []

    /// Folders handed over by macOS: opened in Finder with Ancla, dropped on the Dock icon, or given to the `ancla`
    /// command. The app opens one folder at a time, so of several the last one opens.
    func application(_ application: NSApplication, open urls: [URL]) {
        guard didFinishLaunching else {
            launchURLs += urls
            return
        }
        // Snapshot runs open only their own folders.
        if SnapshotMode.isActive { return }
        guard let item = urls.last(where: Workspace.isFolder) ?? urls.last else { return }
        workspace.openHandedOver(item)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { workspace.showWelcomeIfNoWindow() }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        workspace.appBecameActive()
    }

    func applicationDidResignActive(_ notification: Notification) {
        workspace.appResignedActive()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Unsaved notes are saved without asking; when one cannot be saved the app stays open with the reason shown.
    /// With automatic saving on, the folder's changes are then committed and pushed: the app waits for that, never
    /// longer than `Workspace.quitLimit`.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        #if ANCLA_DEVELOPMENT
        if SnapshotMode.isActive, !SnapshotMode.quitsLikeTheApp { return .terminateNow }
        #endif
        guard workspace.saveAllNotes() else { return .terminateCancel }
        let waits = workspace.saveBeforeQuit {
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return waits ? .terminateLater : .terminateNow
    }

    private var keyNoteWindow: NoteWindowController? {
        NSApp.keyWindow?.windowController as? NoteWindowController
    }

    // MARK: - Menu actions

    private(set) var settings: SettingsWindowController?

    @objc func showSettings(_ sender: Any?) {
        if settings == nil { settings = SettingsWindowController(workspace: workspace) }
        settings?.showWindow(nil)
    }

    /// Closes the Settings window and forgets it, so the next one is built afresh. Snapshot steps change where the
    /// app says it is, which Settings reads when it is built.
    func discardSettings() {
        settings?.close()
        settings = nil
    }
    @objc func newNote(_ sender: Any?) {
        keyNoteWindow?.newNoteBesideCurrent()
    }
    @objc func openFolder(_ sender: Any?) {
        workspace.presentOpenPanel()
    }
    @objc func quickOpen(_ sender: Any?) {
        keyNoteWindow?.showQuickOpen()
    }
    @objc func searchInNotes(_ sender: Any?) {
        keyNoteWindow?.showSearch()
    }
    @objc func saveNote(_ sender: Any?) {
        keyNoteWindow?.save()
    }
    @objc func syncNow(_ sender: Any?) {
        workspace.git?.syncNow()
    }
    @objc func toggleNoteList(_ sender: Any?) {
        keyNoteWindow?.togglePanel(.left)
    }
    @objc func toggleBacklinks(_ sender: Any?) {
        keyNoteWindow?.togglePanel(.right)
    }
    @objc func toggleTags(_ sender: Any?) {
        keyNoteWindow?.toggleTags()
    }
    @objc func toggleSourceMode(_ sender: Any?) {
        keyNoteWindow?.toggleSourceMode()
    }
    @objc func actualSize(_ sender: Any?) {
        workspace.preferences.textScale = TextScale.standard
    }
    @objc func makeTextBigger(_ sender: Any?) {
        workspace.preferences.textScale = TextScale.bigger(workspace.preferences.textScale)
    }
    @objc func makeTextSmaller(_ sender: Any?) {
        workspace.preferences.textScale = TextScale.smaller(workspace.preferences.textScale)
    }
    @objc func goBack(_ sender: Any?) {
        keyNoteWindow?.goBack()
    }
    @objc func goForward(_ sender: Any?) {
        keyNoteWindow?.goForward()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(openFolder(_:)):
            return true
        case #selector(newNote(_:)):
            return keyNoteWindow?.canMakeNote ?? false
        case #selector(saveNote(_:)):
            return keyNoteWindow.map { !$0.session.isReadOnly } ?? false
        case #selector(syncNow(_:)):
            return workspace.git?.canSyncNow ?? false
        case #selector(toggleNoteList(_:)):
            let model = keyNoteWindow?.panels.model
            item.state = model?.leftVisible == true && model?.showingTags != true ? .on : .off
            return keyNoteWindow != nil
        case #selector(toggleTags(_:)):
            let model = keyNoteWindow?.panels.model
            item.state = model?.leftVisible == true && model?.showingTags == true ? .on : .off
            return keyNoteWindow != nil
        case #selector(toggleBacklinks(_:)):
            item.state = keyNoteWindow?.panels.model.rightVisible == true ? .on : .off
            return keyNoteWindow != nil
        case #selector(toggleSourceMode(_:)):
            item.state = keyNoteWindow?.sourceModeState ?? .off
            return keyNoteWindow != nil
        case #selector(quickOpen(_:)):
            return keyNoteWindow?.canLeaveNote ?? false
        case #selector(searchInNotes(_:)):
            return keyNoteWindow != nil && workspace.index != nil
        case #selector(showSettings(_:)):
            return true
        case #selector(actualSize(_:)):
            return workspace.preferences.textScale != TextScale.standard
        case #selector(makeTextBigger(_:)):
            return workspace.preferences.textScale < TextScale.range.upperBound
        case #selector(makeTextSmaller(_:)):
            return workspace.preferences.textScale > TextScale.range.lowerBound
        case #selector(goBack(_:)):
            return keyNoteWindow.map { $0.canLeaveNote && $0.session.history.canGoBack } ?? false
        case #selector(goForward(_:)):
            return keyNoteWindow.map { $0.canLeaveNote && $0.session.history.canGoForward } ?? false
        default:
            return true
        }
    }
}
