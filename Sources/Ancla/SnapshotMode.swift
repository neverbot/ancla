import AnclaEditor
import AppKit

/// Development aid: with `ANCLA_SNAPSHOT=<dir>` set, the app runs each step in `steps`, waits for the window to
/// settle, writes `<dir>/<NN>-<name>.png` of the key window, and quits. Lets the interface be checked without
/// screen-recording permission. The run never reads the saved preferences: it opens fixture folders written under
/// `<dir>`.
@MainActor
enum SnapshotMode {
    /// A named change to the interface, photographed after it settles.
    struct Step {
        let name: String
        /// False for a step that only changes state, photographed by the steps after it.
        var snaps = true
        /// The window to photograph; the key window when nil.
        var window: (@MainActor () -> NSWindow?)? = nil
        let setup: @MainActor () async -> Void
    }

    static var steps: [Step] = [
        Step(name: "welcome", setup: {}),
        Step(name: "welcome-no-notes") {
            await open { try SnapshotFixtures.makeEmptyFolder(in: $0) }
        },
        Step(name: "open-fixture", snaps: false) {
            await open { try SnapshotFixtures.makeFolder(in: $0) }
        },
        Step(name: "note-plain", setup: {}),
        Step(name: "note-edited") {
            guard let editor = workspace?.windows.values.first?.editor else { return }
            let end = NSRange(location: (editor.textView.string as NSString).length, length: 0)
            editor.textView.insertText("Typed.", replacementRange: end)
        },
        Step(name: "styled-typewriter-day") {
            guard let editor = readmeEditor else { return }
            let end = (editor.textView.string as NSString).length
            editor.textView.setSelectedRange(NSRange(location: end, length: 0))
            await settle(editor)
        },
        Step(name: "styled-caret-on-link") {
            guard let editor = readmeEditor else { return }
            let link = (editor.textView.string as NSString).range(of: "the setup guide")
            editor.textView.setSelectedRange(NSRange(location: link.location + 4, length: 0))
            await settle(editor)
        },
        Step(name: "styled-caret-in-code") {
            guard let editor = readmeEditor else { return }
            let code = (editor.textView.string as NSString).range(of: "water --bed")
            editor.textView.setSelectedRange(NSRange(location: code.location + 2, length: 0))
            await settle(editor)
        },
        Step(name: "blocks-day", window: { blocksEditor?.view.window }) {
            guard let workspace else { return }
            workspace.openNote(path: "blocks.md")
            guard let editor = blocksEditor else { return }
            await settle(editor)
            caretAtEnd(editor)
        },
        Step(name: "blocks-night", window: { blocksEditor?.view.window }) {
            guard let editor = blocksEditor else { return }
            editor.setTheme(themed(.night))
            await settle(editor)
        },
        Step(name: "blocks-caret-in-code", window: { blocksEditor?.view.window }) {
            guard let editor = blocksEditor else { return }
            editor.setTheme(themed(.day))
            await settle(editor)
            let code = (editor.textView.string as NSString).range(of: "for bed")
            editor.textView.setSelectedRange(NSRange(location: code.location + 2, length: 0))
        },
        Step(name: "blocks-caret-in-table", window: { blocksEditor?.view.window }) {
            guard let editor = blocksEditor else { return }
            let cell = (editor.textView.string as NSString).range(of: "Roses and")
            editor.textView.setSelectedRange(NSRange(location: cell.location + 2, length: 0))
            await settle(editor)
        },
        Step(name: "blocks-task-clicked", window: { blocksEditor?.view.window }) {
            guard let editor = blocksEditor else { return }
            caretAtEnd(editor)
            // Lets the restyled lines be laid out before their positions are read.
            try? await Task.sleep(for: .milliseconds(300))
            let box = (editor.textView.string as NSString).range(of: "[ ] Order")
            click(editor.textView, at: NSRange(location: box.location + 1, length: 1))
            await settle(editor)
        },
        Step(name: "blocks-task-undone", snaps: false) {
            guard let editor = blocksEditor else { return }
            editor.textView.undoManager?.undo()
            await settle(editor)
            let restored = (editor.textView.string as NSString).range(of: "[ ] Order").location != NSNotFound
            print("snapshot: task click undone \(restored)")
        },
        Step(name: "image", window: { imagesEditor?.view.window }) {
            guard let workspace else { return }
            workspace.openNote(path: "images.md")
            guard let editor = imagesEditor else { return }
            caretAtEnd(editor)
            await settle(editor)
            // The decode finishes after the first rendering; its lines are styled again when it does.
            try? await Task.sleep(for: .milliseconds(500))
        },
        Step(name: "image-caret-on-line", window: { imagesEditor?.view.window }) {
            guard let editor = imagesEditor else { return }
            let image = (editor.textView.string as NSString).range(of: "Beds seen")
            editor.textView.setSelectedRange(NSRange(location: image.location + 2, length: 0))
        },
        Step(name: "link-hover-broken", window: { linksEditor?.view.window }) {
            guard let workspace else { return }
            workspace.openNote(path: "links.md")
            guard let editor = linksEditor else { return }
            caretAtEnd(editor)
            await settle(editor)
            try? await Task.sleep(for: .milliseconds(300))
            guard let hit = linkHit(editor, text: "watering notes") else {
                print("snapshot: no link under the broken link's text")
                return
            }
            editor.showHoverLabel(for: hit)
        },
        Step(name: "link-hover-file", window: { linksEditor?.view.window }) {
            guard let editor = linksEditor else { return }
            editor.hideHoverLabel()
            guard let hit = linkHit(editor, text: "sowing script") else {
                print("snapshot: no link under the script link's text")
                return
            }
            editor.showHoverLabel(for: hit)
        },
        Step(name: "navigated", window: { setupEditor?.view.window }) {
            guard let editor = linksEditor else { return }
            editor.hideHoverLabel()
            clickLink(editor, text: "how to install")
            guard let setup = setupEditor else {
                print("snapshot: the link did not open its note")
                return
            }
            await settle(setup)
        },
        Step(name: "titlebar-arrows", window: { setupEditor?.view.window }) {
            workspace?.windows["guides/setup.md"]?.navigation.showForSnapshot()
        },
        Step(name: "navigated-back", window: { linksEditor?.view.window }) {
            guard let controller = workspace?.windows["guides/setup.md"] else { return }
            controller.goBack()
            guard let editor = linksEditor else { return }
            await settle(editor)
            controller.navigation.showForSnapshot()
        },
        Step(name: "panels-floating", window: { setupWindow?.window }) {
            guard let workspace else { return }
            workspace.openNote(path: "guides/setup.md")
            guard let controller = setupWindow else { return }
            await settle(controller.editor)
            caretAtEnd(controller.editor)
            controller.togglePanel(.left)
            controller.togglePanel(.right)
        },
        Step(name: "panels-floating-night", window: { setupWindow?.window }) {
            guard let controller = setupWindow else { return }
            controller.editor.setTheme(themed(.night))
            await settle(controller.editor)
        },
        Step(name: "panels-floating-after-typing", window: { setupWindow?.window }) {
            guard let controller = setupWindow else { return }
            let end = NSRange(location: (controller.editor.textView.string as NSString).length, length: 0)
            controller.editor.textView.insertText(" ", replacementRange: end)
            await settle(controller.editor)
            let open = controller.panels.model.leftVisible || controller.panels.model.rightVisible
            print("snapshot: floating panels open after typing: \(open)")
        },
        Step(name: "panels-pinned-night", window: { setupWindow?.window }) {
            guard let controller = setupWindow else { return }
            controller.togglePanel(.left)
            controller.togglePanel(.right)
            controller.panels.model.onTogglePin?(.left)
            controller.panels.model.onTogglePin?(.right)
            await settle(controller.editor)
        },
        Step(name: "panels-pinned", window: { setupWindow?.window }) {
            guard let controller = setupWindow else { return }
            controller.editor.setTheme(themed(.day))
            await settle(controller.editor)
        },
        Step(name: "panels-pinned-after-typing", window: { setupWindow?.window }) {
            guard let controller = setupWindow else { return }
            let end = NSRange(location: (controller.editor.textView.string as NSString).length, length: 0)
            controller.editor.textView.insertText(" ", replacementRange: end)
            await settle(controller.editor)
            let open = controller.panels.model.leftVisible && controller.panels.model.rightVisible
            print("snapshot: pinned panels open after typing: \(open)")
        },
        Step(name: "panels-pinned-minimum", window: { setupWindow?.window }) {
            guard let controller = setupWindow, let window = controller.window else { return }
            window.setContentSize(NSSize(width: 200, height: 200))
            window.setContentSize(window.contentMinSize)
            await settle(controller.editor)
            print("snapshot: pinned minimum content size \(window.contentLayoutRect.size)")
        },
        Step(name: "panels-unpinned-left", window: { setupWindow?.window }) {
            guard let controller = setupWindow, let window = controller.window else { return }
            window.setContentSize(NSSize(width: 1100, height: 760))
            controller.panels.model.onTogglePin?(.left)
            await settle(controller.editor)
        },
        Step(name: "quick-open", window: { readmeWindow?.window }) {
            guard let workspace else { return }
            workspace.openNote(path: "readme.md")
            guard let controller = readmeWindow else { return }
            await settle(controller.editor)
            controller.showQuickOpen()
            controller.quickOpen.setQuery("se")
            print("snapshot: quick open \"se\" lists \(controller.quickOpen.resultPaths)")
        },
        Step(name: "quick-open-night", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow else { return }
            controller.editor.setTheme(themed(.night))
            await settle(controller.editor)
        },
        Step(name: "quick-open-no-match", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow else { return }
            controller.editor.setTheme(themed(.day))
            await settle(controller.editor)
            controller.quickOpen.setQuery("zzz")
        },
        Step(name: "quick-open-empty-query", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow else { return }
            controller.quickOpen.setQuery("")
            print("snapshot: quick open lists first \(controller.quickOpen.resultPaths.prefix(4))")
        },
        Step(name: "quick-open-second-row", window: { readmeWindow?.window }) {
            readmeWindow?.quickOpen.moveSelection(by: 1)
        },
        Step(name: "quick-open-small-window", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let window = controller.window else { return }
            window.setContentSize(NSSize(width: 200, height: 200))
            window.setContentSize(window.contentMinSize)
            await settle(controller.editor)
            print("snapshot: quick open in \(window.contentLayoutRect.size)")
        },
        Step(name: "quick-open-closed", snaps: false) {
            readmeWindow?.quickOpen.close()
        },
        Step(name: "panels-overflow", window: { setupWindow?.window }) {
            guard let controller = setupWindow, let window = controller.window else { return }
            controller.panels.model.onTogglePin?(.left)
            controller.togglePanel(.left)
            controller.togglePanel(.right)
            try? await Task.sleep(for: .milliseconds(400))
            window.setContentSize(NSSize(width: 700, height: 760))
            controller.panels.maximumWindowWidth = 700
            controller.togglePanel(.left)
            controller.togglePanel(.right)
            try? await Task.sleep(for: .milliseconds(300))
            let width = window.contentLayoutRect.width
            print("snapshot: overflow at width \(width): \(controller.panels.placementSummary)")
        },
        Step(name: "panels-overflow-room", window: { setupWindow?.window }) {
            guard let controller = setupWindow, let window = controller.window else { return }
            controller.panels.maximumWindowWidth = nil
            window.setContentSize(NSSize(width: 1000, height: 760))
            try? await Task.sleep(for: .milliseconds(300))
            let width = window.contentLayoutRect.width
            print("snapshot: room at width \(width): \(controller.panels.placementSummary)")
        },
        Step(name: "panels-column-keeps-top-line", window: { workspace?.windows["long.md"]?.window }) {
            guard let workspace else { return }
            workspace.openNote(path: "long.md")
            guard let controller = workspace.windows["long.md"] else { return }
            await settle(controller.editor)
            let text = controller.editor.textView.string as NSString
            let middle = text.range(of: "\n", range: NSRange(location: text.length / 2, length: text.length / 2))
            controller.editor.scroll(to: .location(NoteLocation(
                path: "long.md", selection: 0, scrollOffset: middle.location + 1)))
            try? await Task.sleep(for: .milliseconds(200))
            let before = controller.editor.currentLocation().scrollOffset
            controller.togglePanel(.left)
            try? await Task.sleep(for: .milliseconds(600))
            let after = controller.editor.currentLocation().scrollOffset
            print("snapshot: first visible character before the column changed \(before), after \(after)")
        },
        Step(name: "watch-reloaded", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let files = workspace?.files else { return }
            controller.window?.setContentSize(NSSize(width: 900, height: 600))
            controller.save()
            try? await Task.sleep(for: .milliseconds(800))
            let text = controller.editor.textView.string + "\nAdded from outside.\n"
            do { try files.write(Data(text.utf8), to: "readme.md") } catch { print("snapshot: \(error)") }
            await waitUntil { controller.editor.textView.string == text }
            await settle(controller.editor)
            let shown = controller.editor.textView.string == text
            let edited = controller.session.isEdited
            print("snapshot: unedited note reloaded \(shown), edited \(edited), notice \(controller.session.diskNotice == nil ? "none" : "shown")")
        },
        Step(name: "notice-changed-on-disk", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let files = workspace?.files else { return }
            let end = NSRange(location: (controller.editor.textView.string as NSString).length, length: 0)
            controller.editor.textView.insertText("Typed before the change.", replacementRange: end)
            do {
                try files.write(Data("# Garden diary\n\nWritten by another editor.\n".utf8), to: "readme.md")
            } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice != nil }
            await settle(controller.editor)
            print("snapshot: notice \(controller.session.diskNotice?.text ?? "none") with \(controller.editor.noticeBar.actionTitles)")
        },
        Step(name: "notice-used-file-on-disk", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow else { return }
            // Typing and the click are separate events in use; an event lets the typing's undo group close.
            await passEvent()
            controller.editor.noticeBar.press(String(localized: "Use the File on Disk"))
            await settle(controller.editor)
            let text = controller.editor.textView.string
            let edited = controller.session.isEdited
            let action = controller.editor.textView.undoManager?.undoActionName ?? ""
            print("snapshot: after using the file: \(text.debugDescription), edited \(edited), undo \"\(action)\"")
        },
        Step(name: "notice-undone", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow else { return }
            controller.editor.textView.undoManager?.undo()
            await settle(controller.editor)
            let typed = controller.editor.textView.string.contains("Typed before the change.")
            let edited = controller.session.isEdited
            print("snapshot: undo brought the typed text back \(typed), edited \(edited)")
        },
        Step(name: "own-save", snaps: false) {
            guard let controller = readmeWindow else { return }
            controller.save()
            try? await Task.sleep(for: .milliseconds(1200))
            let edited = controller.session.isEdited
            print("snapshot: after saving: notice \(controller.session.diskNotice?.text ?? "none"), edited \(edited)")
        },
        Step(name: "notice-kept-my-text", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let files = workspace?.files else { return }
            let end = NSRange(location: (controller.editor.textView.string as NSString).length, length: 0)
            controller.editor.textView.insertText(" Mine.", replacementRange: end)
            let mine = controller.editor.textView.string
            do { try files.write(Data("Theirs.\n".utf8), to: "readme.md") } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice != nil }
            controller.editor.noticeBar.press(String(localized: "Keep My Text"))
            controller.save()
            let onDisk = (try? files.read("readme.md")).map { String(decoding: $0, as: UTF8.self) }
            print("snapshot: kept my text and saved: file holds it \(onDisk == mine), notice \(controller.session.diskNotice?.text ?? "none")")
        },
        Step(name: "notice-save-refused", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let files = workspace?.files else { return }
            let end = NSRange(location: (controller.editor.textView.string as NSString).length, length: 0)
            controller.editor.textView.insertText(" Unsaved.", replacementRange: end)
            do { try files.write(Data("Written just before the save.\n".utf8), to: "readme.md") } catch {
                print("snapshot: \(error)")
            }
            // Saved before the file event arrives.
            let saved = controller.save()
            let onDisk = (try? files.read("readme.md")).map { String(decoding: $0, as: UTF8.self) }
            print("snapshot: save over another write: saved \(saved), file kept theirs \(onDisk == "Written just before the save.\n"), notice \(controller.session.diskNotice?.text ?? "none")")
            try? await Task.sleep(for: .milliseconds(1000))
        },
        Step(name: "notice-unreadable-change", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let files = workspace?.files else { return }
            controller.editor.noticeBar.press(String(localized: "Keep My Text"))
            controller.save()
            let end = NSRange(location: (controller.editor.textView.string as NSString).length, length: 0)
            controller.editor.textView.insertText(" Edited again.", replacementRange: end)
            let large = Data(repeating: UInt8(ascii: "x"), count: RepositoryFiles.defaultMaxSize + 1)
            do { try files.write(large, to: "readme.md") } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice != nil }
            print("snapshot: too large while edited: notice \(controller.session.diskNotice?.text ?? "none") with \(controller.editor.noticeBar.actionTitles), edited \(controller.session.isEdited)")
        },
        Step(name: "unreadable-change-kept", snaps: false) {
            guard let controller = readmeWindow, let files = workspace?.files else { return }
            let mine = controller.editor.textView.string
            controller.editor.noticeBar.press(String(localized: "Keep My Text"))
            let saved = controller.save()
            let onDisk = (try? files.read("readme.md")).map { String(decoding: $0, as: UTF8.self) }
            print("snapshot: kept text over a large file: saved \(saved), file holds it \(onDisk == mine)")
            try? await Task.sleep(for: .milliseconds(1200))
        },
        Step(name: "notice-removed", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let root = workspace?.root else { return }
            do { try FileManager.default.removeItem(at: root.appendingPathComponent("readme.md")) } catch {
                print("snapshot: \(error)")
            }
            await waitUntil { controller.session.diskNotice != nil }
            print("snapshot: notice \(controller.session.diskNotice?.text ?? "none")")
        },
        Step(name: "notice-removed-night", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow else { return }
            controller.editor.setTheme(themed(.night))
            await settle(controller.editor)
        },
        Step(name: "removed-note-saved", snaps: false) {
            guard let controller = readmeWindow, let files = workspace?.files else { return }
            controller.save()
            let back = (try? files.read("readme.md")) != nil
            print("snapshot: saving wrote the removed note again \(back)")
        },
        Step(name: "notice-folder-unavailable", window: { readmeWindow?.window }) {
            guard let controller = readmeWindow, let root = workspace?.root else { return }
            controller.editor.setTheme(themed(.day))
            await settle(controller.editor)
            let moved = root.deletingLastPathComponent().appendingPathComponent("fixture-moved")
            do { try FileManager.default.moveItem(at: root, to: moved) } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice != nil }
            let editable = controller.editor.textView.isEditable
            print("snapshot: folder moved: notice \(controller.session.diskNotice?.text ?? "none"), editable \(editable)")
            controller.open("blocks.md", scrollingTo: nil, newWindow: false)
            controller.goBack()
            print("snapshot: folder moved: still shows \(controller.session.path), can leave \(controller.canLeaveNote)")
        },
        Step(name: "folder-back", snaps: false) {
            guard let controller = readmeWindow, let root = workspace?.root else { return }
            let moved = root.deletingLastPathComponent().appendingPathComponent("fixture-moved")
            do { try FileManager.default.moveItem(at: moved, to: root) } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice == nil }
            let editable = controller.editor.textView.isEditable
            print("snapshot: folder back: notice \(controller.session.diskNotice?.text ?? "none"), editable \(editable)")
        },
        Step(name: "renamed-letter-case", window: { workspace?.windows["Readme.md"]?.window }) {
            guard let controller = readmeWindow, let root = workspace?.root else { return }
            let from = root.appendingPathComponent("readme.md"), to = root.appendingPathComponent("Readme.md")
            do { try FileManager.default.moveItem(at: from, to: to) } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.path == "Readme.md" }
            print("snapshot: renamed by case: window shows \(controller.session.path), title \(controller.window?.title ?? "")")
        },
        Step(name: "other-encoding", window: { legacyWindow?.window }) {
            guard let workspace else { return }
            workspace.openNote(path: "legacy.md")
            guard let controller = legacyWindow else { return }
            await settle(controller.editor)
            let editable = controller.editor.textView.isEditable
            let shows = controller.editor.textView.string.contains("señora’s shed: 5 €")
            print("snapshot: other encoding: notice \(controller.session.notice?.text ?? "none"), editable \(editable), text decoded \(shows), buttons \(controller.editor.noticeBar.actionTitles)")
            // Saving a note in another encoding never writes it.
            let before = try? workspace.files?.read("legacy.md")
            controller.save()
            let after = try? workspace.files?.read("legacy.md")
            print("snapshot: saving left the file untouched \(before == after)")
        },
        Step(name: "other-encoding-converted", window: { legacyWindow?.window }) {
            guard let controller = legacyWindow, let files = workspace?.files else { return }
            let shown = controller.editor.textView.string
            controller.editor.noticeBar.press(String(localized: "Convert to UTF-8"))
            await settle(controller.editor)
            let disk = try? files.read("legacy.md")
            let utf8 = disk == Data(shown.utf8)
            let editable = controller.editor.textView.isEditable
            let bar = controller.editor.noticeBar.isHidden ? "hidden" : "shown"
            print("snapshot: converted: file is the shown text in UTF-8 \(utf8), editable \(editable), bar \(bar)")
        },
        Step(name: "settings-day", window: { appDelegate?.settings?.window }) {
            guard let workspace else { return }
            workspace.preferences.appearance = .day
            appDelegate?.showSettings(nil)
            try? await Task.sleep(for: .milliseconds(400))
        },
        Step(name: "settings-night", window: { appDelegate?.settings?.window }) {
            workspace?.preferences.appearance = .night
            try? await Task.sleep(for: .milliseconds(400))
        },
    ] + ThemeName.allCases.flatMap { name in
        [Variant.day, .night].map { variant in
            Step(name: "theme-\(name.rawValue)-\(variant.rawValue)", window: { blocksEditor?.view.window }) {
                guard let workspace else { return }
                workspace.preferences.theme = name
                workspace.preferences.appearance = variant == .day ? .day : .night
                await restyled()
            }
        }
    } + [
        Step(name: "text-scale-200", window: { blocksEditor?.view.window }) {
            guard let workspace, let appDelegate else { return }
            workspace.preferences.theme = .typewriter
            workspace.preferences.appearance = .day
            for _ in 0..<15 { appDelegate.makeTextBigger(nil) }
            await restyled()
        },
        Step(name: "text-scale-80", window: { blocksEditor?.view.window }) {
            guard let appDelegate else { return }
            for _ in 0..<15 { appDelegate.makeTextSmaller(nil) }
            await restyled()
        },
        Step(name: "look-reset", snaps: false) {
            guard let workspace, let appDelegate else { return }
            appDelegate.actualSize(nil)
            workspace.preferences.appearance = .system
            await restyled()
            appDelegate.settings?.close()
        },
        Step(name: "perf", snaps: false) {
            guard PerfProbe.isRequested, let output, let workspace else { return }
            // The table runs twice: typing that widens a column every key, and typing in a cell that stays
            // narrower than its column.
            let runs: [(name: String, note: String, after: String?, erasing: Bool)] = [
                ("long", "long", nil, false), ("table", "table", nil, false),
                ("table-cell", "table", "| 10", true), ("code", "code", nil, false),
            ]
            for run in runs {
                workspace.openNote(path: "\(run.note).md")
                guard let editor = workspace.windows["\(run.note).md"]?.editor else { continue }
                await settle(editor)
                let probe = PerfProbe()
                PerfProbe.shared = probe
                await probe.run(on: editor, count: 200, interval: .milliseconds(80), output: output, name: run.name,
                                after: run.after, erasing: run.erasing)
                PerfProbe.shared = nil
            }
        },
    ]

    private static var readmeEditor: EditorViewController? { workspace?.windows["readme.md"]?.editor }
    private static var blocksEditor: EditorViewController? { workspace?.windows["blocks.md"]?.editor }
    private static var imagesEditor: EditorViewController? { workspace?.windows["images.md"]?.editor }
    private static var linksEditor: EditorViewController? { workspace?.windows["links.md"]?.editor }
    private static var readmeWindow: NoteWindowController? { workspace?.windows["readme.md"] }
    private static var legacyWindow: NoteWindowController? { workspace?.windows["legacy.md"] }
    private static var setupWindow: NoteWindowController? { workspace?.windows["guides/setup.md"] }
    private static var setupEditor: EditorViewController? { workspace?.windows["guides/setup.md"]?.editor }

    /// The link under the middle of the first occurrence of `text`, in the editor's applied rendering.
    private static func linkHit(_ editor: EditorViewController, text: String) -> LinkHit? {
        guard let point = point(editor.textView, of: text) else { return nil }
        return editor.link(at: point)
    }

    /// The middle of the first occurrence of `text`, in the text view's coordinates.
    private static func point(_ textView: NSTextView, of text: String) -> NSPoint? {
        guard let window = textView.window else { return nil }
        let range = (textView.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        let screenRect = textView.firstRect(forCharacterRange: range, actualRange: nil)
        let inWindow = window.convertPoint(fromScreen: NSPoint(x: screenRect.midX, y: screenRect.midY))
        return textView.convert(inWindow, from: nil)
    }

    /// Sends a mouse-down to the middle of `text` when it is link text that a click follows. Nothing is sent
    /// otherwise: the text view's own click handling waits for the mouse-up of a real click.
    private static func clickLink(_ editor: EditorViewController, text: String) {
        let textView = editor.textView
        guard let window = textView.window, let point = point(textView, of: text),
              let hit = editor.link(at: point), hit.follows(command: false),
              let event = NSEvent.mouseEvent(
                with: .leftMouseDown, location: textView.convert(point, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1)
        else {
            print("snapshot: \(text) is not a link a click follows")
            return
        }
        textView.mouseDown(with: event)
    }

    /// Sends a single click to the middle of the characters `range` of `textView`.
    private static func click(_ textView: NSTextView, at range: NSRange) {
        guard let window = textView.window else { return }
        let screenRect = textView.firstRect(forCharacterRange: range, actualRange: nil)
        let point = window.convertPoint(fromScreen: NSPoint(x: screenRect.midX, y: screenRect.midY))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { continue }
            if type == .leftMouseDown { textView.mouseDown(with: event) } else { textView.mouseUp(with: event) }
        }
    }

    private static func caretAtEnd(_ editor: EditorViewController) {
        let end = (editor.textView.string as NSString).length
        editor.textView.setSelectedRange(NSRange(location: end, length: 0))
    }

    /// The default theme in `variant`, at normal size and contrast.
    private static func themed(_ variant: Variant) -> ThemeAttributes {
        ThemeAttributes(
            theme: .builtIn(workspace?.preferences.theme ?? .typewriter), variant: variant, scale: 1,
            increasedContrast: false)
    }

    /// Posts an application event and waits for the run loop to handle it, as between two user actions.
    private static func passEvent() async {
        if let event = NSEvent.otherEvent(
            with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, subtype: 0, data1: 0, data2: 0)
        {
            NSApp.postEvent(event, atStart: false)
        }
        try? await Task.sleep(for: .milliseconds(100))
    }

    /// Waits up to three seconds for `condition`, long enough for a batch of file events.
    private static func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<60 where !condition() {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Waits until the editor's text has its rendering applied.
    private static func settle(_ editor: EditorViewController) async {
        for _ in 0..<100 where editor.applier.rendering?.version != editor.version {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private static var appDelegate: AppDelegate? { NSApp.delegate as? AppDelegate }

    /// Waits until every note window shows the settings' look, and says whether it does.
    private static func restyled() async {
        guard let workspace else { return }
        try? await Task.sleep(for: .milliseconds(100))
        for controller in workspace.windows.values { await settle(controller.editor) }
        let wanted = ThemeAttributes.current(workspace.preferences)
        let windows = workspace.windows.values
        let matching = windows.filter { $0.editor.applier.theme.looksLike(wanted) }.count
        let colours = windows.filter { $0.navigation.tint == wanted.muted }.count
        print("snapshot: look \(wanted.theme.name.rawValue) \(wanted.variant.rawValue) \(wanted.scale): \(matching) of \(windows.count) windows restyled, \(colours) arrows tinted")
    }

    private static var workspace: Workspace? { (NSApp.delegate as? AppDelegate)?.workspace }

    /// Writes a folder with `make` under the output folder, opens it and waits for its index.
    private static func open(_ make: (URL) throws -> URL) async {
        guard let output, let workspace else { return }
        do {
            workspace.open(folder: try make(output))
        } catch {
            print("snapshot: cannot write the fixture: \(error.localizedDescription)")
            return
        }
        for _ in 0..<100 where workspace.index == nil || workspace.isIndexing {
            try? await Task.sleep(for: .milliseconds(50))
        }
        print("snapshot: indexed \(workspace.index?.notes.count ?? 0) notes, showing \(workspace.preferences.lastNotePath ?? "none")")
    }

    /// The folder named by `ANCLA_SNAPSHOT`; an empty value counts as unset.
    static var directory: String? {
        guard let value = ProcessInfo.processInfo.environment["ANCLA_SNAPSHOT"], !value.isEmpty else { return nil }
        return value
    }

    static var isActive: Bool { directory != nil }

    private static var output: URL?

    static func runIfRequested() {
        guard let dir = directory else { return }
        let url = URL(fileURLWithPath: dir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            print("snapshot: cannot create \(url.path): \(error.localizedDescription)")
            NSApp.terminate(nil)
            return
        }
        output = url
        Task { @MainActor in
            var number = 0
            for step in steps {
                await step.setup()
                guard step.snaps else { continue }
                number += 1
                try? await Task.sleep(for: .milliseconds(800))
                snap(String(format: "%02d-%@", number, step.name), window: step.window?())
            }
            NSApp.terminate(nil)
        }
    }

    /// Writes a PNG of `window` (the key window, or the first visible one, when nil), title bar included.
    static func snap(_ name: String, window chosen: NSWindow?) {
        guard let output else { return }
        guard
            let window = chosen ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
            let view = window.contentView?.superview ?? window.contentView,
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else {
            print("snapshot \(name): no window")
            return
        }
        // cacheDisplay leaves glass materials transparent; enough to check layout and drawing.
        view.cacheDisplay(in: view.bounds, to: rep)
        let file = output.appendingPathComponent("\(name).png")
        do {
            guard let png = rep.representation(using: .png, properties: [:]) else {
                print("snapshot \(name): no PNG")
                return
            }
            try png.write(to: file)
            print("snapshot: \(file.path)")
        } catch {
            print("snapshot \(name): \(error.localizedDescription)")
        }
    }
}
