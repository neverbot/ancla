#if ANCLA_DEVELOPMENT
import AnclaCore
import AnclaEditor
import AnclaGit
import AppKit

/// Development aid: with `ANCLA_SNAPSHOT=<dir>` set, the app runs each step in `steps`, writes
/// `<dir>/<NN>-<name>.png` of the window the step names, rendered at twice the point size, and quits. Lets the
/// interface be checked without screen-recording permission. The run never reads the saved preferences.
///
/// Steps are independent: before each one every window closes, the look goes back to Typewriter by day at
/// normal size with no pinned panels, and the step gets its own fresh copy of the fixture notes. `NN` is the
/// step's place in the full list, so a file keeps its name when `ANCLA_SNAPSHOT_ONLY=<name>,<name>…` runs only the
/// steps whose names contain one of the given words.
///
/// Compiled only into development builds: debug builds and `scripts/make-app.sh --development`.
@MainActor
enum SnapshotMode {
    /// What a step starts from.
    enum Folder {
        /// No folder opened for the step.
        case none
        /// A folder with no notes.
        case empty
        /// A fresh copy of the fixture notes, with one note open.
        case notes(String)
        /// A fresh copy of the garden notes the documentation shows, with one note open.
        case docs(String)
    }

    /// A named change to the interface, photographed after it settles.
    struct Step {
        let name: String
        let folder: Folder
        /// False for a step that only checks state and prints what it found.
        var snaps = true
        /// The window to photograph; the step's note window, or the key window, when nil.
        var window: (@MainActor (NoteWindowController?) -> NSWindow?)? = nil
        /// The part of the window to photograph, in the window's coordinates; the whole window when nil.
        var crop: (@MainActor (NoteWindowController?) -> NSRect?)? = nil
        /// The note stays as it opened, at rest; other steps start with the caret at the end of the note.
        var atRest = false
        let setup: @MainActor (NoteWindowController?) async -> Void
        /// Runs after the photograph.
        let cleanup: @MainActor (NoteWindowController?) async -> Void
    }

    /// A step that opens `path` in a fresh copy of the fixture and photographs its window.
    private static func note(
        _ name: String, _ path: String = "readme.md", snaps: Bool = true, atRest: Bool = false,
        window: (@MainActor (NoteWindowController) -> NSWindow?)? = nil,
        cleanup: @escaping @MainActor (NoteWindowController) async -> Void = { _ in },
        _ setup: @escaping @MainActor (NoteWindowController) async -> Void
    ) -> Step {
        Step(
            name: name, folder: .notes(path), snaps: snaps,
            window: { controller in controller.flatMap { window?($0) ?? $0.window } }, atRest: atRest,
            setup: { controller in if let controller { await setup(controller) } },
            cleanup: { controller in if let controller { await cleanup(controller) } })
    }

    /// A step with no note window of its own.
    private static func app(
        _ name: String, folder: Folder = .none, window: @escaping @MainActor () -> NSWindow?,
        _ setup: @escaping @MainActor () async -> Void
    ) -> Step {
        Step(name: name, folder: folder, window: { _ in window() }, setup: { _ in await setup() }, cleanup: { _ in })
    }

    static var steps: [Step] {
        let documentation = only.contains { $0.hasPrefix("docs") } ? docs : []
        return start + editing + formatting + blocks + frames + preview + tables + math + diagrams + scrolling + deleting + reloading + source + links + panels + noteList + search + tags + quickOpen + watching + encodings + imageAdding + looks + git + gitAccount
            + (gitClones != nil ? gitPull + gitAutoSave : [])
            + (PerfProbe.isRequested ? [perf] : [])
            + (memoryNote != nil ? [memory] : [])
            + documentation
    }

    private static var start: [Step] { [
        app("welcome", window: { workspace?.welcomeWindow }) {
            workspace?.showWelcome(.start)
        },
        app("welcome-no-notes", folder: .empty, window: { workspace?.welcomeWindow }) {},
        note("welcome-reopen", "compost.md", snaps: false) { controller in
            // Reopening the app with every window closed and notes in the folder shows a note.
            controller.window?.close()
            try? await Task.sleep(for: .milliseconds(200))
            workspace?.showWelcomeIfNoWindow()
            try? await Task.sleep(for: .milliseconds(300))
            let shown = workspace?.windows.keys.sorted() ?? []
            print("snapshot: welcome-reopen: shows \(shown)")
            check(shown == ["compost.md"], "welcome-reopen", "the last note shown opens again")
            check(workspace?.welcomeWindow?.isVisible != true, "welcome-reopen", "the welcome page stays hidden")
        },
    ] }

    private static var editing: [Step] { [
        // A note opens at rest: front matter and heading rendered, no frame, the caret parked at the body's start.
        note("note-as-opened", atRest: true) { controller in
            await settle(controller.editor)
            checkRest(controller, "note-as-opened", caretBefore: "\n# Garden diary")
        },
        note("note-as-opened-heading", "compost.md", atRest: true) { controller in
            await settle(controller.editor)
            checkRest(controller, "note-as-opened-heading", caretBefore: "# Compost")
        },
        // The first key types at the parked caret and ends the rest: the caret's line shows its markup.
        note("note-first-key", atRest: true) { controller in
            await settle(controller.editor)
            let textView = controller.editor.textView
            if let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: textView.window?.windowNumber ?? 0, context: nil, characters: "x",
                charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7) {
                textView.keyDown(with: event)
            }
            await settle(controller.editor)
            let typed = (textView.string as NSString).range(of: "---\nx\n# Garden diary").location != NSNotFound
            check(typed && !controller.editor.rest.isResting, "note-first-key", "typed at the parked caret, rest ended")
        },
        note("note-styled") { _ in },
        note("note-edited") { controller in
            type("Typed.", in: controller)
            await settle(controller.editor)
            print("snapshot: note-edited: edited \(controller.session.isEdited)")
        },
        note("note-undone-to-saved") { controller in
            let saved = controller.editor.textView.string
            type("Typed.", in: controller)
            await passEvent()
            controller.editor.textView.undoManager?.undo()
            await settle(controller.editor)
            let same = controller.editor.textView.string == saved
            print("snapshot: note-undone-to-saved: text as saved \(same), edited \(controller.session.isEdited)")
        },
        note("note-caret-on-link") { controller in
            caret(in: controller, after: "the setup guide", offset: 4)
            await settle(controller.editor)
        },
        note("note-middle") { controller in
            await show(controller, from: "> A garden", caret: nil)
        },
        note("note-caret-in-code") { controller in
            await show(controller, from: "> A garden", caret: "water --bed")
        },
        note("note-caret-in-indented-code") { controller in
            await show(controller, from: "> A garden", caret: "rake --bed")
            caret(in: controller, after: "rake --bed", offset: 0)
            await passEvent()
            let editor = controller.editor
            let font = editor.textView.typingAttributes[.font] as? NSFont
            let colour = editor.textView.typingAttributes[.foregroundColor] as? NSColor
            let ink = editor.applier.theme.base[.foregroundColor] as? NSColor
            let block = editor.textView.typingAttributes[.anclaBlock] is CodeBlockDecoration
            check(font == editor.applier.theme.codeFont && colour == ink && block, "note-caret-in-indented-code",
                  "text typed after the indent is code")
            await show(controller, from: "> A garden", caret: "rake --bed")
        },
        // Fenced and indented code start at the same x.
        note("code-starts") { controller in
            await show(controller, from: "> A garden", caret: nil)
            let textView = controller.editor.textView
            let fenced = left(textView, of: "water --bed")
            let indented = left(textView, of: "rake --bed")
            print("snapshot: code-starts: fenced code at x \(fenced), indented code at x \(indented)")
            check(abs(fenced - indented) < 0.5, "code-starts", "fenced and indented code start at the same x")
        },
        // At twice the text size in a narrow window, code wraps inside its block and no line runs past it.
        note("code-200-narrow") { controller in
            await look(scale: 2)
            await narrow(controller)
            await show(controller, from: "> A garden", caret: nil)
            checkCodeFits(controller.editor, "code-200-narrow")
        },
        note("note-end") { controller in
            controller.editor.textView.scrollToEndOfDocument(nil)
            try? await Task.sleep(for: .milliseconds(300))
        },
        note("note-crlf", "journal/2026/day.md") { controller in
            let before = controller.editor.textView.string.components(separatedBy: "\r\n").count
            controller.editor.textView.insertNewline(nil)
            type("Sun again.", in: controller)
            await settle(controller.editor)
            let after = controller.editor.textView.string.components(separatedBy: "\r\n").count
            print("snapshot: note-crlf: a typed newline is CRLF \(after == before + 1)")
        },
    ] }

    /// The Format menu and File ▸ New Note: their items and keys, and their commands on a synthetic note, undone.
    private static var formatting: [Step] { [
        note("format-menu", snaps: false) { controller in
            let menus = NSApp.mainMenu?.items.compactMap(\.submenu) ?? []
            let items = menus.flatMap(\.items)
            typealias Text = EditorTextView
            let option: NSEvent.ModifierFlags = [.command, .option]
            let shift: NSEvent.ModifierFlags = [.command, .shift]
            let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
            let down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
            var expected: [(Selector, String, NSEvent.ModifierFlags, Int)] = [
                (#selector(Text.formatBold(_:)), "b", .command, 0),
                (#selector(Text.formatItalic(_:)), "i", .command, 0),
                (#selector(Text.formatStrikethrough(_:)), "x", shift, 0),
                (#selector(Text.formatInlineCode(_:)), "c", shift, 0),
                (#selector(Text.formatCodeBlock(_:)), "c", option, 0),
                (#selector(Text.formatLink(_:)), "k", .command, 0),
                (#selector(Text.formatNumberedList(_:)), "7", shift, 0),
                (#selector(Text.formatBulletedList(_:)), "8", shift, 0),
                (#selector(Text.formatQuote(_:)), "9", shift, 0),
                (#selector(Text.formatToggleTask(_:)), "\r", .command, 0),
                (#selector(Text.formatIndent(_:)), "", .command, 0),
                (#selector(Text.formatOutdent(_:)), "", .command, 0),
                (#selector(Text.formatMoveLineUp(_:)), up, option, 0),
                (#selector(Text.formatMoveLineDown(_:)), down, option, 0),
                (#selector(AppDelegate.newNote(_:)), "n", .command, 0),
            ]
            for level in 0...6 { expected.append((#selector(Text.formatHeading(_:)), "\(level)", option, level)) }
            for (action, key, modifiers, tag) in expected {
                let item = items.first { $0.action == action && $0.tag == tag }
                let keyed = item.map {
                    $0.keyEquivalent == key && $0.keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == modifiers
                } ?? false
                check(keyed, "format-menu", "\(NSStringFromSelector(action)) \(tag) is \"\(item?.title ?? "missing")\" with its key")
            }
            let format = NSApp.mainMenu?.items.first { $0.submenu?.items.contains { $0.action == #selector(Text.formatBold(_:)) } == true }
            let titles = NSApp.mainMenu?.items.map(\.title) ?? []
            print("snapshot: format-menu: menus \(titles.joined(separator: " | "))")
            print("snapshot: format-menu: \(format?.submenu?.items.map { $0.isSeparatorItem ? "—" : $0.title }.joined(separator: " | ") ?? "none")")
            let index = titles.firstIndex(of: format?.title ?? "")
            check(index != nil && index == titles.firstIndex(of: String(localized: "Edit")).map { $0 + 1 }, "format-menu", "Format follows Edit")
            if Bundle.main.preferredLocalizations.first == "es" {
                check(format?.title == "Formato", "format-menu", "the menu is in Spanish")
                let bold = items.first { $0.action == #selector(Text.formatBold(_:)) }?.title
                let heading = items.first { $0.action == #selector(Text.formatHeading(_:)) && $0.tag == 2 }?.title
                check(bold == "Negrita" && heading == "Encabezado 2", "format-menu", "its items are in Spanish")
            }
            let textView = controller.editor.textView
            let formatItems = format?.submenu?.items.filter { !$0.isSeparatorItem } ?? []
            check(!formatItems.isEmpty && formatItems.allSatisfy { textView.validateUserInterfaceItem($0) }, "format-menu",
                  "every item is enabled in an editable note")
            textView.isEditable = false
            check(formatItems.allSatisfy { !textView.validateUserInterfaceItem($0) }, "format-menu",
                  "every item is disabled in a read-only note")
            textView.isEditable = true
        },
        note("format-apply", cleanup: { controller in
            let textView = controller.editor.textView
            for _ in 0..<formatUndoSteps { textView.undoManager?.undo() }
            await settle(controller.editor)
            check(textView.string == formatSample, "format-apply", "undoing every command gives the text back")
        }) { controller in
            let textView = controller.editor.textView
            textView.setSelectedRange(NSRange(location: 0, length: (textView.string as NSString).length))
            textView.insertText(formatSample, replacementRange: textView.selectedRange())
            textView.undoManager?.removeAllActions()
            await settle(controller.editor)
            @MainActor func at(_ text: String, _ offset: Int = 1) {
                caret(in: controller, after: text, offset: offset)
            }
            at("Title line")
            let heading = NSMenuItem()
            heading.tag = 2
            textView.formatHeading(heading)
            at("plain word", 7)
            textView.formatBold(nil)
            at("buy milk")
            textView.formatToggleTask(nil)
            textView.formatToggleTask(nil)
            at("second")
            textView.insertTab(nil)
            at("move me")
            textView.formatMoveLineUp(nil)
            await passEvent()
            await settle(controller.editor)
            let text = textView.string
            print("snapshot: format-apply: \(text.debugDescription)")
            check(text.contains("## Title line\r\n"), "format-apply", "the heading is set")
            check(text.contains("plain **word**"), "format-apply", "the word is bold")
            check(text.contains("- [x] buy milk"), "format-apply", "the line is a checked task")
            check(text.contains("- first\r\n  - second"), "format-apply", "Tab indents the list item")
            check(text.contains("move me\r\nabove"), "format-apply", "the line moved up")
            check(!text.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "format-apply", "the note keeps CRLF")
            let selected = (text as NSString).substring(with: textView.selectedRange())
            check(textView.selectedRange().length == 0 && (text as NSString).substring(from: textView.selectedRange().location).hasPrefix("ove me"), "format-apply", "the caret moved with its line \(selected)")
            check(controller.session.isEdited, "format-apply", "the note is edited")
            let names = textView.undoManager?.undoActionName ?? ""
            check(names == String(localized: "Move Line Up"), "format-apply", "the undo step is named \(names)")
        },
        note("format-new-note", "guides/setup.md", cleanup: { $0.panels.renameField?.finish(nil) }) { controller in
            controller.newNoteBesideCurrent()
            let path = "guides/" + String(localized: "Untitled") + ".md"
            await waitUntil { controller.panels.renameField?.isHidden == false }
            check(controller.session.path == path, "format-new-note", "the new note is in the shown note's folder")
            check(read(path) != nil, "format-new-note", "its file exists")
        },
    ] }

    /// The synthetic note the Format steps edit, with CRLF line endings.
    private static let formatSample = [
        "Title line", "", "A plain word here.", "", "buy milk", "", "- first", "- second", "", "above", "move me", "",
    ].joined(separator: "\r\n")

    /// The undoable commands `format-apply` makes.
    private static let formatUndoSteps = 6

    private static var source: [Step] { [
        note("source-day") { controller in
            controller.toggleSourceMode()
            await settle(controller.editor)
        },
        note("source-paper-day") { controller in
            await look(theme: .paper)
            controller.toggleSourceMode()
            await settle(controller.editor)
        },
        note("source-paper-night") { controller in
            await look(theme: .paper, appearance: .night)
            controller.toggleSourceMode()
            await settle(controller.editor)
        },
        note("source-ends-on-other-note") { controller in
            controller.toggleSourceMode()
            await settle(controller.editor)
            let checkedInSource = controller.sourceModeState == .on
            controller.open("compost.md", scrollingTo: nil, newWindow: false)
            await settle(controller.editor)
            try? await Task.sleep(for: .milliseconds(300))
            let editor = controller.editor
            let storage = editor.textView.textStorage
            let paragraphs = storage.map { storage in
                (0..<storage.length).map { storage.attribute(.paragraphStyle, at: $0, effectiveRange: nil) as? NSParagraphStyle }
            } ?? []
            let sourceParagraph = editor.applier.theme.source[.paragraphStyle] as? NSParagraphStyle
            let sourceStyled = !paragraphs.isEmpty && paragraphs.allSatisfy { $0 == sourceParagraph }
            check(controller.session.path == "compost.md", "source-ends-on-other-note", "the other note is open")
            check(checkedInSource, "source-ends-on-other-note", "checkmark on in source")
            check(editor.mode == .styled && !editor.showsSource && editor.gutter.isHidden,
                  "source-ends-on-other-note", "the other note opens styled")
            check(!sourceStyled, "source-ends-on-other-note", "no source style")
            check(controller.sourceModeState == .off, "source-ends-on-other-note", "checkmark off")
        },
        note("source-night") { controller in
            await look(appearance: .night)
            controller.toggleSourceMode()
            await settle(controller.editor)
        },
        note("source-crlf", "journal/2026/day.md") { controller in
            controller.toggleSourceMode()
            await settle(controller.editor)
        },
        note("source-typed") { controller in
            controller.toggleSourceMode()
            caretAtEnd(controller.editor)
            type("Typed.", in: controller)
            controller.editor.textView.insertNewline(nil)
            type("*Not* styled.", in: controller)
            await settle(controller.editor)
            controller.editor.textView.scrollToEndOfDocument(nil)
            try? await Task.sleep(for: .milliseconds(300))
            let lines = controller.editor.gutter.lineStarts
            let counted = LineStarts(controller.editor.textView.string as NSString)
            check(controller.session.isEdited, "source-typed", "edited")
            check(lines == counted, "source-typed", "line numbers follow the text")
            check(onlySourceStyle(controller.editor), "source-typed", "only the source style")
        },
        note("source-styled-again") { controller in
            let textView = controller.editor.textView
            let saved = textView.string
            caret(in: controller, after: "the setup guide", offset: 4)
            type("x", in: controller)
            await settle(controller.editor)
            let selection = textView.selectedRange()
            controller.toggleSourceMode()
            await settle(controller.editor)
            let editedInSource = controller.session.isEdited
            controller.toggleSourceMode()
            await settle(controller.editor)
            let sameSelection = textView.selectedRange() == selection
            textView.undoManager?.undo()
            await settle(controller.editor)
            let sameText = textView.string == saved
            check(sameSelection, "source-styled-again", "selection kept")
            check(editedInSource, "source-styled-again", "still edited in source")
            check(sameText, "source-styled-again", "undo across the toggle gives the saved text")
            check(!controller.session.isEdited, "source-styled-again", "unedited after undo")
        },
        note("source-keeps-top-line", "long.md") { controller in
            let string = controller.editor.textView.string as NSString
            let middle = string.paragraphRange(for: NSRange(location: string.length / 2, length: 0))
            controller.editor.scroll(to: .location(NoteLocation(
                path: controller.session.path, selection: middle.location, scrollOffset: middle.location)))
            await settle(controller.editor)
            try? await Task.sleep(for: .milliseconds(300))
            let before = controller.editor.currentLocation()
            controller.toggleSourceMode()
            await settle(controller.editor)
            let inSource = controller.editor.currentLocation()
            controller.toggleSourceMode()
            await settle(controller.editor)
            let after = controller.editor.currentLocation()
            controller.toggleSourceMode()
            await settle(controller.editor)
            try? await Task.sleep(for: .milliseconds(300))
            print("snapshot: source-keeps-top-line: top \(before.scrollOffset), in source \(inSource.scrollOffset), styled again \(after.scrollOffset)")
            check(inSource.scrollOffset == before.scrollOffset, "source-keeps-top-line", "top line kept in source")
            check(after.scrollOffset == before.scrollOffset, "source-keeps-top-line", "top line kept styled again")
            check(after.selection == before.selection, "source-keeps-top-line", "caret kept")
        },
        note("source-empty") { controller in
            controller.toggleSourceMode()
            let textView = controller.editor.textView
            textView.selectAll(nil)
            textView.deleteBackward(nil)
            await settle(controller.editor)
            let count = controller.editor.gutter.lineStarts.count
            check(textView.string.isEmpty && count == 1, "source-empty", "one line in an empty note")
        },
        note("source-undo-styled-deletion") { controller in
            let textView = controller.editor.textView
            let saved = textView.string
            textView.selectAll(nil)
            textView.deleteBackward(nil)
            await settle(controller.editor)
            controller.toggleSourceMode()
            await settle(controller.editor)
            textView.undoManager?.undo()
            await settle(controller.editor)
            textView.setSelectedRange(NSRange(location: 0, length: 0))
            textView.scrollToBeginningOfDocument(nil)
            try? await Task.sleep(for: .milliseconds(300))
            check(textView.string == saved, "source-undo-styled-deletion", "undo brings the text back")
            check(onlySourceStyle(controller.editor), "source-undo-styled-deletion", "only the source style after undo")
        },
        note("source-bigger-long-numbers", "long.md") { controller in
            await look(scale: TextScale.range.upperBound)
            controller.toggleSourceMode()
            await settle(controller.editor)
            controller.editor.textView.scrollToEndOfDocument(nil)
            try? await Task.sleep(for: .milliseconds(300))
            let editor = controller.editor
            let digits = CGFloat(String(editor.gutter.lineStarts.count).count)
            let digit = ("0" as NSString).size(withAttributes: [.font: editor.applier.theme.sourceFont]).width
            check(editor.textView.textContainerInset.width >= digits * digit + editor.gutter.gap,
                  "source-bigger-long-numbers", "margin holds the numbers")
        },
    ] }

    /// True when every character of the editor's text has the source font and paragraph style, no styled-page
    /// attribute, Muted on the markers of the applied rendering and Ink everywhere else.
    private static func onlySourceStyle(_ editor: EditorViewController) -> Bool {
        guard let storage = editor.textView.textStorage, let rendering = editor.applier.rendering,
              rendering.version == editor.version, rendering.utf16Length == storage.length
        else { return false }
        let theme = editor.applier.theme
        let paragraph = theme.source[.paragraphStyle] as? NSParagraphStyle
        var muted = [Bool](repeating: false, count: storage.length)
        for mark in SourceMarkers.ranges(in: rendering.plan, text: storage.mutableString) {
            for index in mark.location..<min(mark.end, storage.length) { muted[index] = true }
        }
        var plain = true
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, stop in
            let colour = attributes[.foregroundColor] as? NSColor
            let styled = attributes[.anclaBlock] != nil || attributes[.anclaTaskBox] != nil
                || attributes[.anclaBullet] != nil || attributes[.anclaLink] != nil || attributes[.anclaCodeSpan] != nil
                || attributes[.underlineStyle] != nil || attributes[.strikethroughStyle] != nil
            let wrongColour = (range.location..<NSMaxRange(range)).contains { index in
                colour != (muted[index] ? theme.muted : theme.ink)
            }
            if attributes[.font] as? NSFont != theme.sourceFont || attributes[.paragraphStyle] as? NSParagraphStyle != paragraph
                || styled || wrongColour {
                plain = false
                stop.pointee = true
            }
        }
        return plain
    }

    /// Checks found false while the steps ran.
    private static var failedChecks: [String] = []

    /// Checks that the note's page is at rest, with no frame drawn and the caret parked just before `text`.
    private static func checkRest(_ controller: NoteWindowController, _ step: String, caretBefore text: String) {
        let editor = controller.editor
        let caret = editor.textView.selectedRange()
        let wanted = (editor.textView.string as NSString).range(of: text).location
        let frames = editor.textView.editingFrames.count
        check(editor.rest.isResting && frames == 0 && caret == NSRange(location: wanted, length: 0), step,
              "at rest, no frame, caret at \(wanted), found caret \(caret.location) and \(frames) frame(s)")
    }

    /// Checks the native tool tips of the panels: the note list has one over `truncated`, whose name ends in an
    /// ellipsis, that shows its path, and none over `whole`, shown whole; backlinks have one per note.
    private static func checkToolTips(
        _ controller: NoteWindowController, _ step: String, truncated: String, whole: String
    ) {
        let list = controller.panels.panelContent(.left)
        let tips = list.toolTips
        let long = tips.first { $0.text == truncated }
        let shown = long.map { list.toolTip(at: NSPoint(x: $0.rect.midX, y: $0.rect.midY)) } ?? nil
        check(shown == truncated && list.bounds.contains(long?.rect ?? .zero), step,
              "the truncated name shows its path in a tool tip (\(tips.count) tips)")
        check(!tips.contains { $0.text == whole }, step, "a name shown whole has no tool tip")
        let right = controller.panels.panelContent(.right)
        let backlinks = right.toolTips.filter(\.inList)
        let pin = right.toolTips.filter { !$0.inList }.map(\.text)
        let groups = controller.panels.model.backlinks.map(\.source)
        let inside = backlinks.allSatisfy { right.bounds.contains($0.rect) }
        check(!groups.isEmpty && Set(backlinks.map(\.text)) == Set(groups) && inside, step,
              "each backlink note shows its path in a tool tip (\(backlinks.count) tips, \(groups.count) notes)")
        check(pin.count == 1, step, "the pin button has a tool tip: \(pin)")
    }

    /// Prints a check of `step`, and records it when it fails: the run then ends with an error status.
    private static func check(_ holds: Bool, _ step: String, _ what: String) {
        print("snapshot: \(step): \(what) \(holds)")
        if !holds { failedChecks.append("\(step): \(what)") }
    }

    private static var blocks: [Step] { [
        note("blocks-day", "blocks.md") { _ in },
        note("blocks-night", "blocks.md") { _ in await look(appearance: .night) },
        note("blocks-caret-in-code", "blocks.md") { controller in
            caret(in: controller, after: "for bed", offset: 2)
            await settle(controller.editor)
        },
        note("blocks-caret-in-table", "blocks.md") { controller in
            caret(in: controller, after: "Roses and", offset: 2)
            await settle(controller.editor)
        },
        note("blocks-task-clicked", "blocks.md", cleanup: { controller in
            controller.editor.textView.undoManager?.undo()
            await settle(controller.editor)
            let restored = controller.editor.textView.string.contains("[ ] Order")
            print("snapshot: blocks-task-clicked: undo restored the box \(restored)")
        }) { controller in
            let box = (controller.editor.textView.string as NSString).range(of: "[ ] Order")
            click(controller.editor.textView, at: NSRange(location: box.location + 1, length: 1))
            await settle(controller.editor)
            print("snapshot: blocks-task-clicked: checked \(controller.editor.textView.string.contains("[x] Order"))")
        },
        // Code blocks and grids keep the room of a blank line from the text next to them, written or not.
        note("spacing-day", "spacing.md") { controller in
            await settle(controller.editor)
            checkBlockRoom(controller.editor, "spacing-day", blocks: 7)
        },
        note("spacing-night", "spacing.md") { controller in
            await look(appearance: .night)
            checkBlockRoom(controller.editor, "spacing-night", blocks: 7)
        },
        note("spacing-lower-day", "spacing.md") { controller in
            await show(controller, from: "5. Rest", caret: nil)
        },
        note("spacing-table", "spacing.md") { controller in
            await show(controller, from: "Before the table.", caret: nil)
        },
        note("spacing-caret-in-code", "spacing.md") { controller in
            caret(in: controller, after: "sow --row", offset: 2)
            await settle(controller.editor)
        },
    ] + ThemeName.allCases.flatMap { theme in
        [Appearance.day, .night].map { appearance in
            note("spacing-\(theme.rawValue)-\(appearance.rawValue)", "spacing.md", snaps: false) { controller in
                await look(theme: theme, appearance: appearance)
                checkBlockRoom(controller.editor, "spacing-\(theme.rawValue)-\(appearance.rawValue)", blocks: 7)
            }
        }
    } + [
        // Text typed on the blank line after a block keeps the block's room from it.
        note("spacing-typed", "spacing.md") { controller in
            caret(in: controller, after: "A paragraph after the gap.", offset: -1)
            await settle(controller.editor)
            type("Then.", in: controller)
            await settle(controller.editor)
            checkBlockRoom(controller.editor, "spacing-typed", blocks: 7)
        },
        note("image", "images.md") { _ in
            // The decode finishes after the first rendering; its lines are styled again when it does.
            try? await Task.sleep(for: .milliseconds(500))
        },
        note("image-caret-on-line", "images.md") { controller in
            try? await Task.sleep(for: .milliseconds(500))
            caret(in: controller, after: "Beds seen", offset: 2)
            await settle(controller.editor)
        },
    ] }

    /// A frame surrounds the block the caret is in when the block looks different rendered; none elsewhere.
    private static var frames: [Step] {
        [Appearance.day, .night].flatMap { appearance in
            let name = appearance.rawValue
            let places: [(String, String, Int)] = [
                ("none", "paragraph before", 0), ("front-matter", "season", 1), ("code", "for bed", 1),
                ("table", "Roses", 1), ("math", "times", 1),
            ]
            return places.map { place, text, count in
                note("frame-\(place)-\(name)", "frames.md") { controller in
                    await look(appearance: appearance)
                    caret(in: controller, after: text, offset: 2)
                    await settle(controller.editor)
                    let frames = controller.editor.textView.editingFrames.count
                    check(frames == count, "frame-\(place)-\(name)", "\(count) frame(s) drawn, found \(frames)")
                }
            }
        } + [
            // Select All shows every block as markdown and frames none of them.
            note("frame-select-all", "frames.md") { controller in
                caret(in: controller, after: "Roses", offset: 2)
                await settle(controller.editor)
                controller.editor.textView.selectAll(nil)
                await settle(controller.editor)
                let frames = controller.editor.textView.editingFrames.count
                check(frames == 0, "frame-select-all", "no frame drawn, found \(frames)")
            },
            // A line break typed in a code block grows its frame before the new text's rendering lands.
            note("frame-code-return", "frames.md") { controller in
                let editor = controller.editor
                let line = "for bed in beds { water(bed, litres: 4) }"
                caret(in: controller, after: line, offset: (line as NSString).length)
                await settle(editor)
                let before = editor.textView.editingFrames.first?.rect.height ?? 0
                editor.textView.insertNewline(nil)
                editor.textView.displayIfNeeded()
                let typed = editor.textView.editingFrames.first?.rect.height ?? 0
                await settle(editor)
                let rendered = editor.textView.editingFrames.first?.rect.height ?? 0
                print("snapshot: frame-code-return: frame \(before) high, \(typed) once typed, \(rendered) rendered")
                check(typed > before && abs(typed - rendered) < 0.5, "frame-code-return",
                      "the frame grows with the line break")
            },
            // The frame of a table longer than the page is laid out only near the page, and follows it down to the
            // table's last row, photographed there.
            note("frame-long-table", "table.md") { controller in
                let editor = controller.editor
                let textView = editor.textView
                guard let scrollView = textView.enclosingScrollView else { return }
                caret(in: controller, after: "| 2 |", offset: 2)
                await settle(editor)
                let last = (textView.string as NSString).range(of: "\n| 300 |").location + 1
                // The last row's paragraph in text view coordinates.
                let lastRow = {
                    guard let layout = textView.textLayoutManager, let content = layout.textContentManager,
                          let location = content.location(content.documentRange.location, offsetBy: last),
                          let fragment = layout.textLayoutFragment(for: location)
                    else { return NSRect.zero }
                    let origin = textView.textContainerOrigin
                    return fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
                }
                let clip = scrollView.contentView
                var spans = true
                var pages = 0
                while clip.bounds.maxY < textView.frame.maxY, pages < 200 {
                    clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + clip.bounds.height))
                    scrollView.reflectScrolledClipView(clip)
                    textView.displayIfNeeded()
                    pages += 1
                    let visible = textView.visibleRect
                    let frame = textView.editingFrames.first?.rect ?? .zero
                    // Until the last row shows, the frame runs past both edges of the page; that row is laid out once
                    // it shows.
                    let runsPast = frame.minY < visible.minY && frame.maxY > visible.maxY
                    let lastShows = visible.contains(NSPoint(x: visible.midX, y: lastRow().midY))
                    if !lastShows, !runsPast {
                        print("snapshot: frame-long-table: page \(pages) at \(visible.minY)–\(visible.maxY), frame \(frame.minY)–\(frame.maxY)")
                        spans = false
                    }
                }
                check(spans, "frame-long-table", "the frame spans every page inside the table")
                let frames = textView.editingFrames
                let bottom = frames.first?.rect.maxY ?? 0
                let below = bottom - lastRow().maxY
                print("snapshot: frame-long-table: \(pages) pages, frame bottom \(bottom), \(below) below the last row")
                check(frames.count == 1 && below > 0 && below < 20, "frame-long-table",
                      "the frame ends just below the table's last row")
            },
        ]
    }

    /// Holding ⌘ alone shows the block being edited rendered in place; the frame of a block that can show so carries
    /// a hint that never covers the block's text. ⌘ pressed with a key or a click shows nothing.
    private static var preview: [Step] {
        let places: [(String, String, Appearance, Bool)] = [
            ("diagram", "Sow -->", .day, true), ("diagram-night", "Sow -->", .night, true),
            ("math", "times n", .day, true), ("table", "| North | **", .day, true),
            ("table-long", "| North | Roses |", .day, true), ("math-long", "b_i +", .day, true),
            ("math-invalid", "frac{4", .day, true), ("code", "let beds", .day, false),
        ]
        // Blocks low in the note are shown from the long table.
        let low: Set<String> = ["math-invalid", "code"]
        return places.flatMap { place, text, appearance, hinted in
            let from = low.contains(place) ? "| Bed | Plants growing" : "# Preview"
            return [
                note("preview-\(place)-hint", "preview.md") { controller in
                    await look(appearance: appearance)
                    await showPreviewNote(controller, caret: text, from: from)
                    let step = "preview-\(place)-hint"
                    let frames = controller.editor.textView.editingFrames
                    let hints = frames.compactMap(\.hint).count
                    check(frames.count == 1 && hints == (hinted ? 1 : 0), step,
                          "1 frame, \(hinted ? 1 : 0) hint, found \(frames.count) and \(hints)")
                    checkHintClear(controller.editor, step)
                },
                note("preview-\(place)-held", "preview.md") { controller in
                    await look(appearance: appearance)
                    await showPreviewNote(controller, caret: text, from: from)
                    let step = "preview-\(place)-held"
                    let editor = controller.editor
                    let selection = editor.textView.selectedRange()
                    let top = editor.textView.visibleRect.minY
                    await holdCommand(editor)
                    let held = editor.textView.visibleRect.minY
                    check(held == top, step, "the page stays in place (top \(top), held \(held))")
                    await waitUntil(seconds: 10) { !editor.diagrams.isBusy }
                    await settle(editor)
                    try? await Task.sleep(for: .milliseconds(200))
                    let shown = editor.previewed != nil
                    let frames = editor.textView.editingFrames.count
                    check(shown == hinted && (frames == 0) == hinted, step,
                          "previewed \(shown), \(frames) frame(s)")
                    let file = controller.session.onDisk.map { String(decoding: $0, as: UTF8.self) }
                    check(file == editor.textView.string, step, "the text is the file's, unchanged")
                    check(editor.textView.selectedRange() == selection, step, "the caret stays where it was")
                },
            ]
        } + [
            note("preview-released", "preview.md", snaps: false) { controller in
                let editor = controller.editor
                await showPreviewNote(controller, caret: "Sow -->")
                let selection = editor.textView.selectedRange()
                let before = editor.textView.editingFrames.first?.rect
                await holdCommand(editor)
                editor.heldCommandSaw(flagsEvent(editor, []))
                await settle(editor)
                let after = editor.textView.editingFrames.first?.rect
                check(editor.previewed == nil && editor.textView.selectedRange() == selection && before == after,
                      "preview-released", "the source shows again with the caret and frame where they were")
            },
            note("preview-shortcut", "preview.md", snaps: false) { controller in
                let editor = controller.editor
                await showPreviewNote(controller, caret: "Sow -->")
                editor.heldCommandSaw(flagsEvent(editor, .command))
                if let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: editor.view.window?.windowNumber ?? 0, context: nil, characters: "s",
                    charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1) {
                    editor.heldCommandSaw(key)
                }
                try? await Task.sleep(for: .milliseconds(600))
                check(editor.previewed == nil, "preview-shortcut", "⌘S held on shows nothing")
                editor.heldCommandSaw(flagsEvent(editor, []))
            },
            note("preview-click", "preview.md", snaps: false) { controller in
                let editor = controller.editor
                await showPreviewNote(controller, caret: "Sow -->")
                await holdCommand(editor)
                let shown = editor.previewed != nil
                if let click = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: .zero, modifierFlags: .command, timestamp: 0,
                    windowNumber: editor.view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1,
                    pressure: 1) {
                    editor.heldCommandSaw(click)
                }
                await settle(editor)
                check(shown && editor.previewed == nil && editor.textView.editingFrames.count == 1, "preview-click",
                      "a click ends the preview at once")
                editor.heldCommandSaw(flagsEvent(editor, []))
            },
            note("preview-typing", "preview.md", snaps: false) { controller in
                let editor = controller.editor
                await showPreviewNote(controller, caret: "Sow -->")
                await holdCommand(editor)
                let shown = editor.previewed != nil
                if let key = NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: editor.view.window?.windowNumber ?? 0, context: nil, characters: "x",
                    charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7) {
                    editor.heldCommandSaw(key)
                    editor.textView.keyDown(with: key)
                }
                await settle(editor)
                let typed = editor.textView.string.contains("Soxw -->")
                check(shown && editor.previewed == nil && typed, "preview-typing",
                      "a key ends the preview and types in the source")
            },
            note("preview-source-view", "preview.md", snaps: false) { controller in
                let editor = controller.editor
                await showPreviewNote(controller, caret: "Sow -->")
                editor.setMode(.source)
                await settle(editor)
                await holdCommand(editor)
                let hints = editor.textView.editingFrames.compactMap(\.hint).count
                check(editor.previewed == nil && hints == 0, "preview-source-view", "no hint and no preview in source")
                editor.heldCommandSaw(flagsEvent(editor, []))
            },
        ]
    }

    /// Opens the preview note at its top with the caret two characters into `caret`.
    private static func showPreviewNote(
        _ controller: NoteWindowController, caret: String, from: String = "# Preview"
    ) async {
        await showDiagrams(controller, from: from, caret: caret)
    }

    /// A change of the modifier keys to `flags` in the editor's window.
    private static func flagsEvent(_ editor: EditorViewController, _ flags: NSEvent.ModifierFlags) -> NSEvent {
        NSEvent.keyEvent(
            with: .flagsChanged, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: editor.view.window?.windowNumber ?? 0, context: nil, characters: "",
            charactersIgnoringModifiers: "", isARepeat: false, keyCode: 55)!
    }

    /// Holds ⌘ alone past the delay.
    private static func holdCommand(_ editor: EditorViewController) async {
        editor.heldCommandSaw(flagsEvent(editor, .command))
        try? await Task.sleep(for: .milliseconds(Int(HeldCommand.delay * 1000) + 150))
        await settle(editor)
    }

    /// Checks that no hint drawn covers a line of text on the page.
    private static func checkHintClear(_ editor: EditorViewController, _ step: String) {
        let textView = editor.textView
        let hints = textView.editingFrames.compactMap(\.hintRect)
        guard !hints.isEmpty, let layout = textView.textLayoutManager else { return }
        let origin = textView.textContainerOrigin
        var covered: [String] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            for line in fragment.textLineFragments {
                let text = line.attributedString.string as NSString
                var end = NSMaxRange(line.characterRange)
                while end > line.characterRange.location, [10, 13].contains(text.character(at: end - 1)) { end -= 1 }
                guard end > line.characterRange.location else { continue }
                let left = origin.x + frame.minX + line.typographicBounds.minX
                let right = left + line.locationForCharacter(at: end).x
                let rect = NSRect(
                    x: left, y: origin.y + frame.minY + line.typographicBounds.minY,
                    width: right - left, height: line.typographicBounds.height)
                if hints.contains(where: { $0.intersects(rect) }) {
                    covered.append(text.substring(with: NSRange(location: line.characterRange.location,
                                                                length: end - line.characterRange.location)))
                }
            }
            return true
        }
        check(covered.isEmpty, step, "the hint covers no text: \(covered)")
    }

    private static var tables: [Step] {
        [Appearance.day, .night].flatMap { appearance in
            let name = appearance.rawValue
            return [
                note("tables-\(name)", "tables.md") { controller in
                    await look(appearance: appearance)
                    checkGrids(controller.editor, "tables-\(name)", count: 3)
                },
                note("tables-200-\(name)", "tables.md") { controller in
                    await look(appearance: appearance, scale: 2)
                    checkGrids(controller.editor, "tables-200-\(name)", count: 3)
                },
                note("tables-200-narrow-\(name)", "tables.md") { controller in
                    await look(appearance: appearance, scale: 2)
                    await narrow(controller)
                    checkGrids(controller.editor, "tables-200-narrow-\(name)", count: 3)
                },
                note("tables-narrow-\(name)", "tables.md") { controller in
                    await look(appearance: appearance)
                    guard let window = controller.window else { return }
                    window.setContentSize(NSSize(width: 420, height: window.contentLayoutRect.height))
                    window.contentView?.layoutSubtreeIfNeeded()
                    await passEvent()
                    await settle(controller.editor)
                    checkGrids(controller.editor, "tables-narrow-\(name)", count: 3)
                },
                note("tables-paper-\(name)", "tables.md") { controller in
                    await look(theme: .paper, appearance: appearance)
                    checkGrids(controller.editor, "tables-paper-\(name)", count: 3)
                },
                note("tables-nested-\(name)", "tables.md") { controller in
                    await look(appearance: appearance)
                    await show(controller, from: "After the table", caret: nil)
                    checkGrids(controller.editor, "tables-nested-\(name)", count: 3)
                },
                note("tables-sans-\(name)", "tables.md") { controller in
                    await look(theme: .sans, appearance: appearance)
                    checkGrids(controller.editor, "tables-sans-\(name)", count: 3)
                },
                note("tables-caret-inside-\(name)", "tables.md") { controller in
                    await look(appearance: appearance)
                    caret(in: controller, after: "Tulips", offset: 2)
                    await settle(controller.editor)
                    checkSource(controller.editor, "tables-caret-inside-\(name)", table: "| Bed |")
                    checkGrids(controller.editor, "tables-caret-inside-\(name)", count: 2)
                },
            ]
        } + [
            // A long table of wrapped cells drawn after every page of it was drawn once: its cells come back as they
            // were first drawn.
            note("tables-wide-scrolled", "wide-table.md") { controller in
                await scrollThrough(controller)
                await show(controller, from: "| 250 |", caret: nil)
                let storage = controller.editor.textView.textStorage
                let row = (controller.editor.textView.string as NSString).range(of: "| 250 |").location
                let decoration = row == NSNotFound ? nil
                    : storage?.attribute(.anclaBlock, at: row, effectiveRange: nil) as? TableRowDecoration
                let kept = decoration?.table?.keptCells
                print("snapshot: tables-wide-scrolled: cells kept \(kept.map { "\($0.texts) texts, \($0.layouts) layouts" } ?? "none")")
                check(kept.map { $0.texts <= 512 && $0.layouts <= 256 } ?? false, "tables-wide-scrolled",
                      "a table keeps only its cells drawn lately")
            },
            // A click in a drawn cell puts the caret in that cell's source and shows the table as its rows; the
            // caret leaving draws the grid again.
            note("tables-cell-clicked", "tables.md") { controller in
                let editor = controller.editor
                guard let point = tableCellPoint(editor, row: "| South", column: 1) else {
                    return check(false, "tables-cell-clicked", "the cell is drawn")
                }
                clickPoint(editor.textView, at: point)
                await settle(editor)
                let text = editor.textView.string as NSString
                let cell = text.range(of: "Tulips")
                let caret = editor.textView.selectedRange().location
                check(caret >= cell.location && caret <= NSMaxRange(cell), "tables-cell-clicked",
                      "the caret lands in the cell's source")
                check(editor.textView.selectedRange().length == 0, "tables-cell-clicked", "the click selects nothing")
                checkSource(editor, "tables-cell-clicked", table: "| Bed |")
            },
            // A double click in a drawn cell selects the word under it, a triple click the row's line.
            note("tables-double-click", "tables.md", snaps: false) { controller in
                let editor = controller.editor
                guard let point = tableCellPoint(editor, row: "| South", column: 1) else {
                    return check(false, "tables-double-click", "the cell is drawn")
                }
                clickPoint(editor.textView, at: point, count: 1)
                clickPoint(editor.textView, at: point, count: 2)
                await settle(editor)
                let text = editor.textView.string as NSString
                let selected = text.substring(with: editor.textView.selectedRange())
                print("snapshot: tables-double-click: selected \"\(selected)\"")
                check(selected == "Tulips", "tables-double-click", "a double click selects the word in the cell")
                clickPoint(editor.textView, at: point, count: 3)
                await settle(editor)
                let line = text.lineRange(for: text.range(of: "| South"))
                let row = editor.textView.selectedRange()
                check(row.location == line.location && NSMaxRange(row) >= NSMaxRange(line) - 1, "tables-double-click",
                      "a triple click selects the row's line")
            },
            // A drag from above a drawn table to below it selects across the table and shows it as its rows.
            note("tables-drag", "tables.md", snaps: false) { controller in
                let editor = controller.editor
                let textView = editor.textView
                let text = textView.string as NSString
                let from = text.range(of: "beds and what").location
                let to = text.range(of: "the table.").location
                guard from != NSNotFound, to != NSNotFound,
                      let start = textPoint(editor, at: from), let end = textPoint(editor, at: to)
                else { return check(false, "tables-drag", "the text around the table is laid out") }
                clickPoint(textView, at: start, dragTo: end)
                await settle(editor)
                let selection = textView.selectedRange()
                print("snapshot: tables-drag: selected \(selection.location)..<\(NSMaxRange(selection)), wanted \(from)..<\(to)")
                check(abs(selection.location - from) <= 1 && abs(NSMaxRange(selection) - to) <= 1, "tables-drag",
                      "the drag selects from where it started to where it ended")
                checkSource(editor, "tables-drag", table: "| Bed |")
            },
            // A drag from a drawn cell selects from the cell's source to the pointer.
            note("tables-drag-from-cell", "tables.md", snaps: false) { controller in
                let editor = controller.editor
                let text = editor.textView.string as NSString
                let to = text.range(of: "the table.").location
                guard let point = tableCellPoint(editor, row: "| South", column: 1, fraction: 0.3),
                      let end = textPoint(editor, at: to)
                else { return check(false, "tables-drag-from-cell", "the cell is drawn") }
                clickPoint(editor.textView, at: point, dragTo: end)
                await settle(editor)
                let selection = editor.textView.selectedRange()
                let cell = text.range(of: "Tulips")
                print("snapshot: tables-drag-from-cell: selected \(selection.location)..<\(NSMaxRange(selection)), cell at \(cell.location)")
                // The rows are taller than the grid, so the pointer ends past the text it was over before.
                let last = text.range(of: "| Pergola").location
                check(selection.location >= cell.location && selection.location <= NSMaxRange(cell)
                      && NSMaxRange(selection) > last, "tables-drag-from-cell",
                      "the drag selects from the cell's source to the pointer")
            },
            note("tables-caret-left", "tables.md", snaps: false) { controller in
                caret(in: controller, after: "Tulips", offset: 2)
                await settle(controller.editor)
                caret(in: controller, after: "After the table", offset: 2)
                await settle(controller.editor)
                checkGrids(controller.editor, "tables-caret-left", count: 3)
            },
            note("tables-link-in-cell", "tables.md", snaps: false) { controller in
                let editor = controller.editor
                let setup = index(editor, of: "the setup guide") + 1
                guard let rect = editor.tableRect(of: setup) else {
                    return check(false, "tables-link-in-cell", "the cell is drawn")
                }
                let point = NSPoint(x: rect.midX, y: rect.midY)
                let hit = editor.link(at: point)
                let text = editor.textView.string as NSString
                let label = hit.map { text.substring(with: $0.textRange) }
                print("snapshot: tables-link-in-cell: link under the point \(label ?? "none")")
                check(label == "the setup guide" && hit?.follows(command: false) == true, "tables-link-in-cell",
                      "a click on link text in a cell follows the link")
                let anchor = hit?.drawnRect ?? .zero
                check(abs(anchor.midY - point.y) < 20, "tables-link-in-cell", "the link's label is placed by its cell")
            },
            // Assistive apps find each drawn table as a table of rows and cells holding the cells' text, placed where
            // the grid draws them; a table shown as its rows is text.
            note("tables-accessibility", "tables.md", snaps: false) { controller in
                checkTableAccessibility(controller.editor, "tables-accessibility")
                caret(in: controller, after: "Tulips", offset: 2)
                await settle(controller.editor)
                let shown = accessibleTables(controller.editor).count
                check(shown == 2, "tables-accessibility", "a table shown as its rows is no table element")
            },
        ]
    }

    /// The table elements the text view offers assistive apps.
    private static func accessibleTables(_ editor: EditorViewController) -> [NSAccessibilityElement] {
        (editor.textView.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
            .filter { $0.accessibilityRole() == .table }
    }

    /// Checks the table elements of `tables.md` with every table drawn as a grid: their rows, cells, texts, headers
    /// and places.
    private static func checkTableAccessibility(_ editor: EditorViewController, _ step: String) {
        let tables = accessibleTables(editor)
        check(tables.count == 3, step, "3 table elements")
        guard let table = tables.first else { return }
        let rows = (table.accessibilityRows() ?? []).compactMap { $0 as? NSAccessibilityElement }
        let texts: [[String]] = rows.map { row in
            (row.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }.map { cell in
                let text = (cell.accessibilityChildren() ?? []).first as? NSAccessibilityElement
                return text?.accessibilityValue() as? String ?? "?"
            }
        }
        print("snapshot: \(step): first table \(table.accessibilityRowCount()) rows, "
              + "\(table.accessibilityColumnCount()) columns: \(texts)")
        check(table.accessibilityRowCount() == 6 && table.accessibilityColumnCount() == 4 && rows.count == 6, step,
              "the first table has 6 rows of 4 columns")
        check(texts.first == ["Bed", "Plants", "Litres", "Notes"], step, "the header row reads the header cells")
        let first = texts.count > 1 ? texts[1] : []
        check(first == ["North", "Roses and a long row of lavender by the wall, with thyme between them", "4",
                        "Water early, see the setup guide"], step, "cells read their text without markup")
        let east = texts.count > 3 ? texts[3] : []
        check(east == ["East", "Beans | peas", "7", ""], step, "an escaped pipe reads as a pipe, a missing cell as empty")
        let west = texts.count > 4 ? texts[4] : []
        check(west == ["West", "Herbs", "2", "Mint"], step, "cells past the header's columns are left out")

        let roles = rows.first.map { row -> [NSAccessibility.Role?] in
            let cell = (row.accessibilityChildren() ?? []).first as? NSAccessibilityElement
            let text = (cell?.accessibilityChildren() ?? []).first as? NSAccessibilityElement
            return [table.accessibilityRole(), row.accessibilityRole(), cell?.accessibilityRole(), text?.accessibilityRole()]
        } ?? []
        check(roles == [.table, .row, .cell, .staticText], step, "table, row, cell and text roles")
        let south = rows.count > 2 ? (rows[2].accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement } : []
        let plants = south.count > 1 ? south[1] : nil
        let header = (plants?.accessibilityColumnHeaderUIElements()?.first as? NSAccessibilityElement)
            .flatMap { ($0.accessibilityChildren()?.first as? NSAccessibilityElement)?.accessibilityValue() as? String }
        let place = plants.map { ($0.accessibilityRowIndexRange(), $0.accessibilityColumnIndexRange()) }
        check(header == "Plants" && place?.0 == NSRange(location: 2, length: 1)
              && place?.1 == NSRange(location: 1, length: 1), step, "a cell knows its row, column and header")

        // The cell element sits where the grid draws the cell, and the text view finds it under a point there.
        let textView = editor.textView
        guard let window = textView.window, let plants,
              let drawn = tableCellPoint(editor, row: "| South", column: 1)
        else { return check(false, step, "the cell is drawn") }
        let screen = window.convertPoint(toScreen: textView.convert(drawn, to: nil))
        let frame = plants.accessibilityFrame()
        print("snapshot: \(step): Tulips drawn at \(screen) on the screen, cell element at \(frame)")
        check(frame.contains(screen), step, "the cell element covers the drawn cell")
        let tableFrame = table.accessibilityFrame()
        check(tableFrame.contains(frame), step, "the table element holds its cells")
        let hit = textView.accessibilityHitTest(screen) as? NSAccessibilityElement
        check(hit?.accessibilityValue() as? String == "Tulips", step, "the text under a drawn cell is the cell's text")
    }

    /// Blocks that change height when the caret enters or leaves them leave the caret's line in place on the page.
    private static var scrolling: [Step] { [
        // A click in a fenced block shows both fences at once, and the clicked line stays under the pointer.
        note("scrolling-code-clicked", "scrolling.md") { controller in
            let editor = controller.editor
            await show(controller, from: "Paragraph 20", caret: nil)
            let clicked = index(editor, of: "water --bed south")
            guard let before = lineTop(editor, at: clicked), let point = textPoint(editor, at: clicked + 2) else {
                return check(false, "scrolling-code-clicked", "the code is laid out")
            }
            clickPoint(editor.textView, at: point)
            await settle(editor)
            let after = lineTop(editor, at: clicked) ?? 0
            print("snapshot: scrolling-code-clicked: clicked line at \(before), then \(after)")
            check(abs(after - before) < 1, "scrolling-code-clicked", "the clicked line stays in place")
            checkFences(editor, "scrolling-code-clicked", shown: true)
        },
        // A click in a fenced block below a table shown as its rows: the table goes back to its grid, and the
        // clicked line stays under the pointer.
        note("scrolling-code-after-table-rows", "scrolling.md") { controller in
            let editor = controller.editor
            await show(controller, from: "Paragraph 20", caret: "Tulips")
            checkSource(editor, "scrolling-code-after-table-rows", table: "| Bed |")
            let clicked = index(editor, of: "water --bed south")
            guard let before = lineTop(editor, at: clicked), let point = textPoint(editor, at: clicked + 2) else {
                return check(false, "scrolling-code-after-table-rows", "the code is laid out")
            }
            clickPoint(editor.textView, at: point)
            await settle(editor)
            let after = lineTop(editor, at: clicked) ?? 0
            print("snapshot: scrolling-code-after-table-rows: clicked line at \(before), then \(after)")
            check(abs(after - before) < 1, "scrolling-code-after-table-rows", "the clicked line stays in place")
            checkFences(editor, "scrolling-code-after-table-rows", shown: true)
        },
        // The caret leaving a table shown as its rows with a key: the line it lands on stays in place.
        note("scrolling-arrow-out-of-table", "scrolling.md", snaps: false) { controller in
            let editor = controller.editor
            await show(controller, from: "Paragraph 20", caret: "Beans")
            let below = index(editor, of: "Between the table")
            let before = lineTop(editor, at: below) ?? 0
            editor.textView.moveDown(nil)
            editor.textView.moveDown(nil)
            editor.textView.moveToBeginningOfLine(nil)
            await settle(editor)
            let after = lineTop(editor, at: below) ?? 0
            print("snapshot: scrolling-arrow-out-of-table: line below at \(before), then \(after)")
            check(editor.textView.selectedRange().location == below, "scrolling-arrow-out-of-table", "the caret left")
            check(abs(after - before) < 1, "scrolling-arrow-out-of-table", "the caret's line stays in place")
            checkGrids(editor, "scrolling-arrow-out-of-table", count: 1)
        },
        // The caret entering a table drawn as a grid from below with a key: the row it lands on stays in place.
        note("scrolling-arrow-into-table", "scrolling.md", snaps: false) { controller in
            let editor = controller.editor
            await show(controller, from: "Paragraph 20", caret: "Between the table")
            editor.textView.moveToBeginningOfLine(nil)
            let row = index(editor, of: "| East")
            let before = lineTop(editor, at: row) ?? 0
            editor.textView.moveUp(nil)
            editor.textView.moveUp(nil)
            await settle(editor)
            let after = lineTop(editor, at: row) ?? 0
            print("snapshot: scrolling-arrow-into-table: row at \(before), then \(after)")
            check(abs(after - before) < 1, "scrolling-arrow-into-table", "the row stays in place")
            checkSource(editor, "scrolling-arrow-into-table", table: "| Bed |")
        },
        // The caret entering a fenced block from below with a key: the code above it stays in place.
        note("scrolling-arrow-into-code", "scrolling.md", snaps: false) { controller in
            let editor = controller.editor
            await show(controller, from: "Paragraph 20", caret: "After the code")
            editor.textView.moveToBeginningOfLine(nil)
            let code = index(editor, of: "water --bed east")
            let before = lineTop(editor, at: code) ?? 0
            editor.textView.moveUp(nil)
            editor.textView.moveUp(nil)
            await settle(editor)
            let after = lineTop(editor, at: code) ?? 0
            print("snapshot: scrolling-arrow-into-code: code line at \(before), then \(after)")
            check(abs(after - before) < 1, "scrolling-arrow-into-code", "the code stays in place")
            checkFences(editor, "scrolling-arrow-into-code", shown: true)
        },
        // A click in a table drawn as a grid, with the caret in the code below: the row clicked stays near the
        // pointer.
        note("scrolling-table-clicked", "scrolling.md") { controller in
            let editor = controller.editor
            await show(controller, from: "Paragraph 20", caret: "water --bed south")
            guard let point = tableCellPoint(editor, row: "| South", column: 1) else {
                return check(false, "scrolling-table-clicked", "the cell is drawn")
            }
            let pointer = editor.textView.convert(point, to: nil).y
            clickPoint(editor.textView, at: point)
            await settle(editor)
            let row = lineTop(editor, at: index(editor, of: "| South")) ?? 0
            let height = editor.applier.theme.codeFont.boundingRectForFont.height
            print("snapshot: scrolling-table-clicked: pointer at \(pointer), row's line top at \(row)")
            let below = row - height
            check(row >= pointer && below <= pointer, "scrolling-table-clicked", "the clicked row shows under the pointer")
            checkSource(editor, "scrolling-table-clicked", table: "| Bed |")
            checkFences(editor, "scrolling-table-clicked", shown: false)
        },
    ] }

    /// A selection of several lines near the bottom of the page, made with the mouse and deleted with the Delete
    /// key; then what automatic saving does once typing stops (the note written, the link index read again). The
    /// caret's line stays where the deletion left it, on the page.
    private static var deleting: [Step] { [
        note("deleting-plain", "deleting.md") { controller in
            await checkDeletion(controller, "deleting-plain", from: "Line 3 of section 5", to: "Line 4 of section 5")
        },
        note("deleting-table", "deleting.md", snaps: false) { controller in
            await checkDeletion(controller, "deleting-table", from: "First point of section 5", to: "Line 1 of section 5")
        },
        note("deleting-math", "deleting.md", snaps: false) { controller in
            await checkDeletion(controller, "deleting-math", from: "Line 1 of section 5", to: "Line 2 of section 5")
        },
        note("deleting-diagram", "deleting.md", snaps: false) { controller in
            await checkDeletion(controller, "deleting-diagram", from: "Line 2 of section 5", to: "Line 3 of section 5")
        },
        note("deleting-heading", "deleting.md", snaps: false) { controller in
            await checkDeletion(controller, "deleting-heading", from: "Line 4 of section 4", to: "Paragraph 5 has")
        },
        // Undo, Redo, typing and many lines inserted at once, each followed by the note written.
        note("deleting-undo-typing", "deleting.md", snaps: false) { controller in
            let step = "deleting-undo-typing"
            await checkDeletion(controller, step, from: "Line 3 of section 5", to: "Line 4 of section 5")
            let textView = controller.editor.textView
            textView.undoManager?.undo()
            await checkStaysAfterSaving(controller, step, "undo")
            textView.undoManager?.redo()
            await checkStaysAfterSaving(controller, step, "redo")
            type("More words about the paths.", in: controller)
            await checkStaysAfterSaving(controller, step, "typing")
            let lines = (1...12).map { "Inserted line \($0) about the beds." }.joined(separator: "\n\n")
            type(lines, in: controller)
            await checkStaysAfterSaving(controller, step, "many lines inserted")
        },
    ] }

    /// The note rewritten on disk by another program while it is open with no edits: the line at the caret, or the
    /// first line on the page when the caret is off it, stays where it was on the page.
    private static var reloading: [Step] { [
        note("reloading-above", "deleting.md", snaps: false) { controller in
            // Section 2 loses its table and diagram, far above the page.
            await checkReload(controller, "reloading-above", caret: "Line 2 of section 5") { text in
                let start = text.range(of: "| Bed | Plants | Litres |\n|:----|:------:|-------:|\n| North 2")!.lowerBound
                let end = text.range(of: "Line 3 of section 2")!.lowerBound
                return text.replacingCharacters(in: start..<end, with: "A short line instead.\n\n")
            }
        },
        note("reloading-below", "deleting.md", snaps: false) { controller in
            await checkReload(controller, "reloading-below", caret: "Line 2 of section 5") { text in
                text.replacingOccurrences(of: "Line 3 of section 8", with: "A longer third line of section 8, rewritten")
            }
        },
        note("reloading-inside", "deleting.md", snaps: false) { controller in
            await checkReload(controller, "reloading-inside", caret: "Line 2 of section 5") { text in
                text.replacingOccurrences(of: "Line 1 of section 5,", with: "The first line of section 5, rewritten,")
            }
        },
        note("reloading-caret-off-page", "deleting.md", snaps: false) { controller in
            await checkReload(controller, "reloading-caret-off-page", caret: nil) { text in
                let start = text.range(of: "| Bed | Plants | Litres |\n|:----|:------:|-------:|\n| North 2")!.lowerBound
                let end = text.range(of: "Line 3 of section 2")!.lowerBound
                return text.replacingCharacters(in: start..<end, with: "A short line instead.\n\n")
            }
        },
        // Typed text, then the file changed on disk: Use the File on Disk replaces the text as one edit.
        note("reloading-file-on-disk", "deleting.md", snaps: false) { controller in
            let step = "reloading-file-on-disk"
            let editor = controller.editor
            let textView = editor.textView
            await placeCaret(controller, at: "Line 2 of section 5")
            let original = textView.string
            type("Typed. ", in: controller)
            await settle(editor)
            write(withoutTableOfSection2(original), to: controller.session.path)
            await waitUntil(seconds: 5) { controller.session.diskNotice != nil }
            await settle(editor)
            textView.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
            let anchor = "Line 2 of section 5, plain words"
            let before = visibleY(editor, at: index(editor, of: anchor))
            controller.editor.noticeBar.press(String(localized: "Use the File on Disk"))
            await settle(editor)
            textView.displayIfNeeded()
            try? await Task.sleep(for: .milliseconds(500))
            let after = visibleY(editor, at: index(editor, of: anchor))
            print("snapshot: \(step): \"\(anchor)\" at \(before), after Use the File on Disk at \(after)")
            check(textView.string == withoutTableOfSection2(original), step, "the note shows the file's text")
            check(textView.selectedRange().location == index(editor, of: anchor), step, "the caret stays on its text")
            check(abs(after - before) < 1, step, "the line stays in place on the page")
        },
        // The file rewritten in another encoding, then as UTF-8 again: the text shows read-only with its notice, then
        // editable, each time where it was.
        note("reloading-other-encoding", "deleting.md", snaps: false) { controller in
            let step = "reloading-other-encoding"
            let editor = controller.editor
            let textView = editor.textView
            await placeCaret(controller, at: "Line 2 of section 5")
            let anchor = "Line 2 of section 5, plain words"
            let latin = "Caf\u{E9} garden.\n\n" + withoutTableOfSection2(textView.string)
            for (label, text, bytes) in [
                ("other encoding", latin, latin.data(using: .isoLatin1)!),
                ("UTF-8 again", String(latin.dropFirst(14)), Data(latin.dropFirst(14).utf8)),
            ] {
                let before = visibleY(editor, at: index(editor, of: anchor))
                do { try workspace?.files?.write(bytes, to: controller.session.path) } catch { print("snapshot: \(error)") }
                await waitUntil(seconds: 5) { textView.string == text }
                await settle(editor)
                textView.displayIfNeeded()
                try? await Task.sleep(for: .milliseconds(500))
                let after = visibleY(editor, at: index(editor, of: anchor))
                print("snapshot: \(step): \(label): \"\(anchor)\" at \(before), after the reload at \(after), "
                      + "notice \(controller.session.notice.map { "\($0)" } ?? "none")")
                check(textView.string == text, step, "\(label): the note shows the file's text")
                check(textView.selectedRange().location == index(editor, of: anchor), step,
                      "\(label): the caret stays on its text")
                check(abs(after - before) < 1, step, "\(label): the line stays in place on the page")
            }
        },
    ] }

    /// The deleting note without the table, the line after it and the code block of section 2.
    private static func withoutTableOfSection2(_ text: String) -> String {
        let start = text.range(of: "| Bed | Plants | Litres |\n|:----|:------:|-------:|\n| North 2")!.lowerBound
        let end = text.range(of: "$$\nw_{2}")!.lowerBound
        return text.replacingCharacters(in: start..<end, with: "A short line instead.\n\n")
    }

    /// Scrolls the second line of section 5 near the bottom of the page as a scroll wheel does and clicks the caret
    /// into `text`.
    private static func placeCaret(_ controller: NoteWindowController, at text: String) async {
        let editor = controller.editor
        wheel(editor, to: index(editor, of: "Line 2 of section 5"), below: 380)
        try? await Task.sleep(for: .milliseconds(1500))
        if let point = textPoint(editor, at: index(editor, of: text)) { clickPoint(editor.textView, at: point) }
        await settle(editor)
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Where the line holding the character at `index` is below the top of the text view's visible part, whatever
    /// the notice bar adds above the page; -1 when it is not laid out.
    private static func visibleY(_ editor: EditorViewController, at index: Int) -> CGFloat {
        guard let y = pageY(editor, at: index), let scrollView = editor.textView.enclosingScrollView else { return -1 }
        return y + scrollView.contentInsets.top
    }

    /// Scrolls the second line of section 5 near the bottom of the page as a scroll wheel does, clicks the caret
    /// into `caret` (or leaves it at the end of the note, off the page), has another program write `rewrite` of the
    /// note to its file and checks that the line at the caret, or the line at the top of the page, stays in place.
    private static func checkReload(
        _ controller: NoteWindowController, _ step: String, caret: String?, _ rewrite: (String) -> String
    ) async {
        let editor = controller.editor
        let textView = editor.textView
        guard let scrollView = textView.enclosingScrollView else { return }
        wheel(editor, to: index(editor, of: "Line 2 of section 5"), below: 380)
        try? await Task.sleep(for: .milliseconds(1500))
        if let caret, let point = textPoint(editor, at: index(editor, of: caret)) {
            clickPoint(textView, at: point)
            await settle(editor)
            try? await Task.sleep(for: .milliseconds(300))
        }
        let topPoint = NSPoint(x: textView.textContainerOrigin.x + 1,
                               y: scrollView.contentView.bounds.minY + scrollView.contentInsets.top + 1)
        let anchorText: String
        if caret != nil {
            let location = textView.selectedRange().location
            anchorText = (textView.string as NSString).substring(with: NSRange(location: location, length: 30))
        } else {
            // The first plain line below the top of the page, whose words name its section.
            let top = textView.characterIndexForInsertion(at: topPoint)
            let text = textView.string as NSString
            let next = text.range(of: "Line ", range: NSRange(location: top, length: text.length - top)).location
            anchorText = text.substring(with: NSRange(location: next, length: 30))
        }
        let before = pageY(editor, at: index(editor, of: anchorText)) ?? -1
        let rewritten = rewrite(textView.string)
        write(rewritten, to: controller.session.path)
        await waitUntil(seconds: 5) { textView.string == rewritten }
        await settle(editor)
        textView.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(500))
        let anchor = index(editor, of: anchorText)
        let after = pageY(editor, at: anchor) ?? -1
        print("snapshot: \(step): \"\(anchorText)\" at \(before), after the reload at \(after)")
        check(textView.string == rewritten, step, "the note shows the file's new text")
        if caret != nil {
            check(textView.selectedRange().location == anchor, step, "the caret stays on its text")
        }
        check(abs(after - before) < 1, step, "the line stays in place on the page")
    }

    /// Scrolls `from` near the bottom of the page as a scroll wheel does, selects from it to the end of `to` with the
    /// mouse, deletes the selection with the Delete key and checks that the caret's line stays at the selection's
    /// first line, then that it stays once the note is written.
    private static func checkDeletion(_ controller: NoteWindowController, _ step: String, from: String, to: String) async {
        let editor = controller.editor
        let textView = editor.textView
        let start = index(editor, of: from)
        let end = NSMaxRange((textView.string as NSString).range(of: to))
        wheel(editor, to: start, below: 380)
        // Diagrams are laid out off the main thread, and drawn when ready.
        try? await Task.sleep(for: .milliseconds(1500))
        guard let a = textPoint(editor, at: start), let b = textPoint(editor, at: end - 1) else {
            return check(false, step, "the selection is laid out")
        }
        clickPoint(textView, at: a, dragTo: NSPoint(x: b.x + 8, y: b.y))
        await settle(editor)
        try? await Task.sleep(for: .milliseconds(300))
        let selected = textView.selectedRange()
        let before = pageY(editor, at: start) ?? -1
        if let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: textView.window?.windowNumber ?? 0, context: nil, characters: "\u{7F}",
            charactersIgnoringModifiers: "\u{7F}", isARepeat: false, keyCode: 51) {
            textView.keyDown(with: event)
        }
        await settle(editor)
        textView.displayIfNeeded()
        let after = pageY(editor, at: textView.selectedRange().location) ?? -1
        print("snapshot: \(step): selected \(selected), first line at \(before), caret after deleting at \(after)")
        check(selected.location == start && selected.length > 0, step, "the mouse selected from the first line")
        // The merged paragraph may take the spacing of the paragraph whose end it keeps.
        check(abs(after - before) < 4, step, "the caret stays on the selection's first line")
        await checkStaysAfterSaving(controller, step, "delete")
    }

    /// Checks that the line at the caret, as the last action left it, stays where it is on the page once the
    /// rendering lands and the note is written, as automatic saving writes it once typing stops.
    private static func checkStaysAfterSaving(_ controller: NoteWindowController, _ step: String, _ action: String) async {
        let editor = controller.editor
        let textView = editor.textView
        guard let scrollView = textView.enclosingScrollView else { return }
        await settle(editor)
        textView.displayIfNeeded()
        let caret = textView.selectedRange().location
        let before = pageY(editor, at: caret)
        var applied = false
        editor.onApply = { _ in applied = true }
        controller.write(reporting: false)
        await waitUntil(seconds: 5) { applied }
        editor.onApply = nil
        textView.displayIfNeeded()
        try? await Task.sleep(for: .milliseconds(300))
        let after = pageY(editor, at: caret)
        let page = scrollView.contentView.bounds.height - scrollView.contentInsets.top - scrollView.contentInsets.bottom
        let shown = after.map { $0 >= 0 && $0 < page } ?? false
        let still = before.flatMap { first in after.map { abs($0 - first) < 1 } } ?? false
        print("snapshot: \(step): \(action): caret \(caret) at \(before.map { "\($0)" } ?? "nil"), "
              + "after writing at \(after.map { "\($0)" } ?? "nil") of \(page)")
        check(applied, step, "\(action): writing the note restyled it")
        check(still && shown, step, "\(action): the caret's line stays in place on the page after writing")
    }

    /// Where the line holding the character at `index` is below the top of the page, as laid out now; nil when that
    /// line is not laid out.
    private static func pageY(_ editor: EditorViewController, at index: Int) -> CGFloat? {
        let textView = editor.textView
        guard let scrollView = textView.enclosingScrollView, let layout = textView.textLayoutManager,
              let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: index),
              let fragment = layout.textLayoutFragment(for: location), fragment.state == .layoutAvailable
        else { return nil }
        let inParagraph = index - content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
        let line = fragment.textLineFragments.first { inParagraph < NSMaxRange($0.characterRange) } ?? fragment.textLineFragments.last
        let top = fragment.layoutFragmentFrame.minY + (line?.typographicBounds.minY ?? 0) + textView.textContainerOrigin.y
        return top - scrollView.contentView.bounds.minY - scrollView.contentInsets.top
    }

    /// Scrolls down the page in steps of `step` points, drawing each, as a scroll wheel does, until `offset` sits
    /// `below` points under the top of the page.
    private static func wheel(_ editor: EditorViewController, to offset: Int, below: CGFloat, step: CGFloat = 40) {
        let textView = editor.textView
        guard let scrollView = textView.enclosingScrollView else { return }
        let clip = scrollView.contentView
        for _ in 0..<2000 {
            if let y = pageY(editor, at: offset), y <= below + step { break }
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + step))
            scrollView.reflectScrolledClipView(clip)
            textView.displayIfNeeded()
        }
    }

    /// The offset of the first occurrence of `text` in the editor's note.
    private static func index(_ editor: EditorViewController, of text: String) -> Int {
        (editor.textView.string as NSString).range(of: text).location
    }

    /// The top of the line holding the character at `index`, laid out now, in window coordinates (y up).
    private static func lineTop(_ editor: EditorViewController, at index: Int) -> CGFloat? {
        let textView = editor.textView
        guard index != NSNotFound, let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: index)
        else { return nil }
        layout.ensureLayout(for: NSTextRange(location: content.documentRange.location, end: location)
            ?? layout.documentRange)
        guard let fragment = layout.textLayoutFragment(for: location),
              let start = fragment.textElement?.elementRange?.location
        else { return nil }
        let inParagraph = index - content.offset(from: content.documentRange.location, to: start)
        let line = fragment.textLineFragments.first {
            inParagraph >= $0.characterRange.location && inParagraph < NSMaxRange($0.characterRange)
        } ?? fragment.textLineFragments.first
        // A row drawn as a grid is measured from the top of its row of the grid.
        let inFragment = (fragment as? BlockLayoutFragment)?.tableRowTop ?? line?.typographicBounds.minY ?? 0
        let top = fragment.layoutFragmentFrame.minY + inFragment
        return textView.convert(NSPoint(x: 0, y: top + textView.textContainerOrigin.y), to: nil).y
    }

    /// Checks that both fence lines of the note's fenced block are shown, each on a line of its own, or hidden.
    private static func checkFences(_ editor: EditorViewController, _ step: String, shown: Bool) {
        let text = editor.textView.string as NSString
        let opening = text.range(of: "```sh").location
        let closing = text.range(of: "```", range: NSRange(location: opening + 3, length: text.length - opening - 3))
            .location
        guard opening != NSNotFound, closing != NSNotFound,
              let layout = editor.textView.textLayoutManager, let content = layout.textContentManager
        else { return check(false, step, "the fences are found") }
        for (name, at) in [("opening", opening), ("closing", closing)] {
            guard let location = content.location(content.documentRange.location, offsetBy: at),
                  let fragment = layout.textLayoutFragment(for: location)
            else { return check(false, step, "the \(name) fence is laid out") }
            let height = fragment.textLineFragments.first?.typographicBounds.height ?? 0
            let colour = editor.textView.textStorage?.attribute(.foregroundColor, at: at, effectiveRange: nil) as? NSColor
            let visible = height > 1 && colour != .clear
            check(visible == shown, step, "the \(name) fence is \(shown ? "shown" : "hidden")")
        }
    }

    /// Checks that `count` tables are drawn as grids, each inside the text column.
    private static func checkGrids(_ editor: EditorViewController, _ step: String, count: Int) {
        guard let storage = editor.textView.textStorage else { return }
        var grids = 0
        var widest: CGFloat = 0
        var agree = true
        storage.enumerateAttribute(.anclaBlock, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            guard let row = value as? TableRowDecoration, let table = row.table else { return }
            if row.row == 0 {
                grids += 1
                if !table.singleLinesAgree() { agree = false }
            }
            widest = max(widest, row.indent + table.width)
        }
        let column = editor.applier.columnWidth
        print("snapshot: \(step): \(grids) grids, widest reaches \(widest) of a \(column) point column")
        check(grids == count, step, "\(count) tables drawn as grids")
        check(widest <= column, step, "no grid drawn outside the column")
        check(agree, step, "cells measured on one line draw on one line")
    }

    /// Checks that the table whose header starts with `header` shows as its rows: every character visible, in the
    /// code font, with no grid.
    private static func checkSource(_ editor: EditorViewController, _ step: String, table header: String) {
        guard let storage = editor.textView.textStorage, let rendering = editor.applier.rendering else { return }
        let text = storage.string as NSString
        let start = text.range(of: header).location
        guard let table = rendering.plan.tables.first(where: { $0.range.location == start }) else {
            return check(false, step, "the table is found")
        }
        var source = true
        storage.enumerateAttributes(in: table.range.nsRange) { attributes, _, stop in
            let font = attributes[.font] as? NSFont
            if attributes[.anclaBlock] != nil || font?.familyName != editor.applier.theme.codeFont.familyName
                || (font?.pointSize ?? 0) < 1 || attributes[.foregroundColor] as? NSColor == .clear {
                source = false
                stop.pointee = true
            }
        }
        check(source, step, "the table shows as its rows")
    }

    /// The middle of the text of cell `column` in the drawn row whose line starts with `row`, at `fraction` of the
    /// cell's width, in the text view's coordinates.
    private static func tableCellPoint(
        _ editor: EditorViewController, row: String, column: Int, fraction: CGFloat = 0.5
    ) -> NSPoint? {
        let textView = editor.textView
        let text = textView.string as NSString
        let line = text.range(of: row).location
        guard line != NSNotFound, let layout = textView.textLayoutManager, let content = layout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: line),
              let fragment = layout.textLayoutFragment(for: location),
              let decoration = textView.textStorage?.attribute(.anclaBlock, at: line, effectiveRange: nil)
                as? TableRowDecoration
        else { return nil }
        guard let geometry = decoration.table?.geometry else { return nil }
        guard column < geometry.columnWidths.count, decoration.row < geometry.rowHeights.count else { return nil }
        let padding = textView.textContainer?.lineFragmentPadding ?? 0
        let x = padding + decoration.indent + CGFloat(geometry.columnLeft(column))
            + fraction * CGFloat(geometry.columnWidths[column])
        let y = fragment.layoutFragmentFrame.minY + decoration.top + CGFloat(geometry.rule)
            + CGFloat(geometry.rowHeights[decoration.row]) / 2
        return NSPoint(x: x + textView.textContainerOrigin.x, y: y + textView.textContainerOrigin.y)
    }

    /// The middle of the left edge of the character at `index`, in the text view's coordinates.
    private static func textPoint(_ editor: EditorViewController, at index: Int) -> NSPoint? {
        let textView = editor.textView
        guard let window = textView.window else { return nil }
        let screen = textView.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
        guard screen.width > 0 else { return nil }
        let rect = textView.convert(window.convertFromScreen(screen), from: nil)
        return NSPoint(x: rect.minX + 1, y: rect.midY)
    }

    /// Clicks at `point`, in the text view's coordinates, as click `count` of a multiple click, dragging to `end`
    /// before the button goes up when there is one. The events after the first are queued before it, for the text
    /// view to read while it tracks the mouse.
    private static func clickPoint(_ textView: NSTextView, at point: NSPoint, count: Int = 1, dragTo end: NSPoint? = nil) {
        guard let window = textView.window else { return }
        let event = { (type: NSEvent.EventType, at: NSPoint) in
            NSEvent.mouseEvent(
                with: type, location: textView.convert(at, to: nil), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: count, pressure: 1)
        }
        if let end, let drag = event(.leftMouseDragged, end) { NSApp.postEvent(drag, atStart: false) }
        if let up = event(.leftMouseUp, end ?? point) { NSApp.postEvent(up, atStart: false) }
        if let down = event(.leftMouseDown, point) { textView.mouseDown(with: down) }
    }

    private static var links: [Step] { [
        note("link-hover-broken", "links.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            hover(controller.editor, text: "watering notes")
        },
        note("link-hover-file", "links.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            hover(controller.editor, text: "sowing script")
        },
        note("link-hover-web", "links.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            hover(controller.editor, text: "seed shop")
        },
        note("link-preview-note", "compost.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            await preview(controller.editor, text: "diary", step: "link-preview-note", starts: "# Garden diary")
        },
        note("link-preview-anchor", "links.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            await preview(controller.editor, text: "how to install", step: "link-preview-anchor", starts: "## Install")
        },
        note("link-preview-same-note", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            await preview(controller.editor, text: "Tasks](#", step: "link-preview-same-note", starts: "## Tasks")
        },
        note("link-preview-web", "links.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            let editor = controller.editor
            guard let point = point(editor.textView, of: "seed shop"), let hit = editor.link(at: point) else {
                return check(false, "link-preview-web", "link found")
            }
            check(EditorViewController.previewTarget(of: hit) == nil, "link-preview-web", "no preview for a web link")
            editor.showHoverLabel(for: hit)
            check(!editor.hoverLabel.isHidden, "link-preview-web", "label shows")
        },
        note("link-preview-night", "compost.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            await look(appearance: .night)
            await preview(controller.editor, text: "diary", step: "link-preview-night", starts: "# Garden diary")
        },
        note("link-preview-short", "compost.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            // A short window: the preview is cut to the room under the link.
            await shorten(controller, to: 330)
            await preview(controller.editor, text: "diary", step: "link-preview-short", starts: "# Garden diary")
        },
        note("link-preview-no-room", "compost.md", cleanup: { $0.editor.hideHoverLabel() }) { controller in
            // Too short for even a cut preview on either side: none shows.
            await shorten(controller, to: 250)
            let editor = controller.editor
            guard let point = point(editor.textView, of: "diary"), let hit = editor.link(at: point) else {
                return check(false, "link-preview-no-room", "link found")
            }
            await editor.showLinkPreviewNow(for: hit)
            check(editor.linkPreview.isHidden, "link-preview-no-room", "no preview")
        },
        note("navigated", "links.md") { controller in
            await follow(controller, link: "how to install")
        },
        note("navigated-arrows", "links.md") { controller in
            await follow(controller, link: "how to install")
            controller.navigation.showForSnapshot()
        },
        note("navigated-back", "links.md") { controller in
            await follow(controller, link: "how to install")
            controller.goBack()
            await settle(controller.editor)
            controller.navigation.showForSnapshot()
            print("snapshot: navigated-back: shows \(controller.session.path)")
        },
    ] }

    /// The note list's row menu and what it does. A menu cannot be photographed: its items are checked instead,
    /// and the photograph shows the outlined row.
    private static var noteList: [Step] { [
        // With every file listed: the note's image folder and its image, the other folders and files dimmed.
        note("list-all-files", "guides/setup.md") { controller in
            await showAllFiles(controller, "list-all-files")
        },
        note("list-all-files-night", "guides/setup.md") { controller in
            await look(appearance: .night)
            await showAllFiles(controller, "list-all-files-night")
        },
        note("list-all-files-paper", "guides/setup.md") { controller in
            await look(theme: .paper)
            await showAllFiles(controller, "list-all-files-paper")
        },
        note("list-all-files-off", "guides/setup.md", snaps: false) { controller in
            await showAllFiles(controller, "list-all-files-off")
            let model = controller.panels.model
            model.preferences.noteListShowsAllFiles = false
            await waitUntil { model.node("guides/setup/photo.png") == nil }
            check(model.node("guides/setup/photo.png") == nil && model.node("img") == nil, "list-all-files-off",
                  "turning the setting off lists only notes again")
            check(model.node("guides/setup.md")?.isNote == true, "list-all-files-off", "the notes stay")
        },
        note("list-all-files-menu", "guides/setup.md", snaps: false) { controller in
            await showAllFiles(controller, "list-all-files-menu")
            guard let node = controller.panels.model.node("guides/setup/photo.png"),
                  let menu = controller.noteListMenu(for: node)
            else { return check(false, "list-all-files-menu", "the file's row has a menu") }
            let newWindow = menu.items.first { $0.title == String(localized: "Open in New Window") }
            check(newWindow?.isEnabled == false, "list-all-files-menu", "a file cannot open in a new window")
            if let menu = menu as? NoteListMenu { menu.menuDidClose(menu) }
            let next = FolderTree.note(replacing: "guides/setup.md", in: controller.panels.model.tree)
            check(next.map(LinkResolver.isMarkdown) == true, "list-all-files-menu", "the note after a trash is a note")
        },
        // A click on a file selects it and gives the list the keyboard; arrows select, Return and a double click
        // open it outside the app, Escape gives the keyboard back. The photograph shows the selected file.
        note("list-file-click", "guides/setup.md") { controller in
            await checkFileClicks(controller, "list-file-click")
        },
        note("list-menu-note", cleanup: { _ in closeListMenu() }) { controller in
            await showListRow(controller, "guides/setup.md")
            let model = controller.panels.model
            guard let node = model.node("guides/setup.md"), let menu = controller.noteListMenu(for: node) else {
                return check(false, "list-menu-note", "the note's row has a menu")
            }
            listMenu = menu
            let titles = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
            print("snapshot: list-menu-note: \(titles.joined(separator: " | "))")
            let expected = [
                "Open in New Window", "Show in Finder", "-", "Rename…", "Move to…", "Duplicate", "-", "New Note",
                "New Folder", "-",
                "Copy Markdown Link", "Copy Path", "-", "Move to Trash",
            ].map { $0 == "-" ? "-" : Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
            check(titles == expected, "list-menu-note", "the note's menu lists its items in order")
            check(model.marked == "guides/setup.md", "list-menu-note", "the row is outlined while its menu shows")
            checkRowHit(controller, "guides/setup.md", "list-menu-note")
        },
        note("list-menu-folder", cleanup: { _ in closeListMenu() }) { controller in
            await showListRow(controller, "guides/setup.md")
            guard let node = controller.panels.model.node("guides"), let menu = controller.noteListMenu(for: node) else {
                return check(false, "list-menu-folder", "the folder's row has a menu")
            }
            listMenu = menu
            let titles = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
            print("snapshot: list-menu-folder: \(titles.joined(separator: " | "))")
            let expected = [
                "New Note", "New Folder", "-", "Rename…", "Move to…", "Show in Finder", "-", "Copy Path", "-",
                "Move to Trash",
            ].map { $0 == "-" ? "-" : Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
            check(titles == expected, "list-menu-folder", "the folder's menu lists its items in order")
            checkRowHit(controller, "guides", "list-menu-folder")
        },
        note("list-rename-field", cleanup: { $0.panels.renameField?.finish(nil) }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.beginRename("guides/setup.md", isFolder: false)
            try? await Task.sleep(for: .milliseconds(300))
            let field = controller.panels.renameField
            let editing = field.map { controller.window?.firstResponder === $0.currentEditor() } ?? false
            check(field?.stringValue == "setup" && editing, "list-rename-field",
                  "the field shows the name without its extension and has the keyboard")
            check(field?.accessibilityLabel() == String(localized: "Name"), "list-rename-field", "the field is labelled")
            check(controller.panels.model.renaming == "guides/setup.md", "list-rename-field", "the row hides its name")
        },
        note("list-rename-refused", window: { $0.window?.attachedSheet }, cleanup: { controller in
            endSheet(controller)
            try? await Task.sleep(for: .milliseconds(200))
            controller.panels.renameField?.finish(nil)
        }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.rename("guides/setup.md", isFolder: false, typed: "compost/heap")
            await waitUntil { controller.window?.attachedSheet != nil }
        },
        note("list-rename-question", window: { $0.window?.attachedSheet }, cleanup: { endSheet($0) }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.rename("guides/setup.md", isFolder: false, typed: "planting")
            await waitUntil { controller.window?.attachedSheet != nil }
            check(controller.window?.attachedSheet != nil, "list-rename-question", "renaming a linked note asks first")
        },
        note("list-rename-links", "guides/setup.md") { controller in
            await showListRow(controller, "guides/setup.md")
            let before = read("readme.md") ?? ""
            guard let files = workspace?.files,
                  let plan = try? NoteMove.plan(renaming: "guides/setup.md", to: "planting.md", files: files)
            else { return check(false, "list-rename-links", "the rename has a plan") }
            let sources = workspace?.index.map { LinkRewriter.sources(in: $0, linkingTo: plan.move) } ?? []
            controller.performMove(plan, updating: sources, change: .rename)
            await waitUntil { controller.panels.model.node("guides/planting.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            let after = read("readme.md") ?? ""
            let expected = before.replacingOccurrences(of: "(guides/setup.md#install)", with: "(guides/planting.md#install)")
            check(after == expected && after != before, "list-rename-links",
                  "only the link destination changed in a linking note")
            check(read("guides/setup.md") == nil, "list-rename-links", "the old name is gone")
            check(controller.session.path == "guides/planting.md", "list-rename-links", "the window follows its note")
            check(controller.window?.title == "planting.md", "list-rename-links", "the title follows")
            check(!controller.session.isEdited, "list-rename-links", "the note has no edits after the rename")
            let undo = controller.editor.textView.undoManager
            check(undo?.undoActionName == String(localized: "Rename"), "list-rename-links", "Undo names the rename")
            undo?.undo()
            await waitUntil { controller.panels.model.node("guides/setup.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(read("readme.md") == before && read("guides/planting.md") == nil, "list-rename-links",
                  "Undo gives the note its name and the links back")
            check(controller.session.path == "guides/setup.md", "list-rename-links", "the window follows the Undo")
            undo?.redo()
            await waitUntil { controller.panels.model.node("guides/planting.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(read("readme.md") == expected && read("guides/setup.md") == nil, "list-rename-links",
                  "Redo renames it again")
        },
        note("list-rename-folder", "guides/setup.md") { controller in
            await showListRow(controller, "guides/setup.md")
            let before = read("links.md") ?? ""
            guard let files = workspace?.files,
                  let plan = try? NoteMove.plan(renaming: "guides", to: "manuals", files: files)
            else { return check(false, "list-rename-folder", "the rename has a plan") }
            let sources = workspace?.index.map { LinkRewriter.sources(in: $0, linkingTo: plan.move) } ?? []
            controller.performMove(plan, updating: sources, change: .rename)
            await waitUntil { controller.panels.model.node("manuals/setup.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(controller.session.path == "manuals/setup.md", "list-rename-folder", "the window follows the folder")
            let links = read("links.md") ?? ""
            check(links.contains("(manuals/setup.md#install)") && links.contains("(manuals/water.md)"),
                  "list-rename-folder", "links into the folder follow it, a missing note's too")
            check(controller.panels.model.expanded.contains("manuals"), "list-rename-folder", "the folder stays open")
            let undo = controller.editor.textView.undoManager
            check(undo?.undoActionName == String(localized: "Rename"), "list-rename-folder", "Undo names the rename")
            undo?.undo()
            await waitUntil { controller.panels.model.node("guides/setup.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(read("links.md") == before && controller.session.path == "guides/setup.md", "list-rename-folder",
                  "Undo gives the folder its name and the links back")
            undo?.redo()
            await waitUntil { controller.panels.model.node("manuals/setup.md") != nil }
            check(controller.session.path == "manuals/setup.md", "list-rename-folder", "Redo renames it again")
        },
        note("list-rename-pair-question", window: { $0.window?.attachedSheet }, cleanup: { endSheet($0) }) {
            controller in
            await showListRow(controller, "guides/setup.md")
            await addSetupFolder()
            controller.rename("guides/setup.md", isFolder: false, typed: "planting")
            await waitUntil { controller.window?.attachedSheet != nil }
            check(controller.window?.attachedSheet != nil, "list-rename-pair-question", "renaming a linked pair asks first")
            let text = controller.linkQuestion(
                for: "guides/setup.md", isFolder: false, companion: "guides/setup", count: 1).informativeText
            let expected = String(format: String(localized: "Its folder “%@” is renamed with it, and the links in both are updated either way."), "setup")
            check(text.hasSuffix(expected), "list-rename-pair-question", "the question says the folder is renamed along")
        },
        note("list-rename-pair-refused", window: { $0.window?.attachedSheet }, cleanup: { controller in
            endSheet(controller)
            try? await Task.sleep(for: .milliseconds(200))
            controller.panels.renameField?.finish(nil)
        }) { controller in
            await showListRow(controller, "guides/setup.md")
            await addSetupFolder()
            _ = try? workspace?.files?.createFolder("guides/Planting")
            controller.rename("guides/setup.md", isFolder: false, typed: "planting")
            await waitUntil { controller.window?.attachedSheet != nil }
            check(read("guides/setup.md") != nil && read("guides/setup/tips.md") != nil, "list-rename-pair-refused",
                  "a name taken for the folder renames neither")
            check(read("guides/planting.md") == nil, "list-rename-pair-refused", "the note keeps its name")
        },
        note("list-rename-pair", "guides/setup.md") { controller in
            await showListRow(controller, "guides/setup.md")
            await addSetupFolder()
            guard let files = workspace?.files,
                  let plan = try? NoteMove.plan(renaming: "guides/setup.md", to: "planting.md", files: files)
            else { return check(false, "list-rename-pair", "the rename has a plan") }
            let count = plan.move.items.count
            check(count == 2, "list-rename-pair", "the folder is renamed with the note")
            let readme = read("readme.md") ?? ""
            let note = read("guides/setup.md") ?? ""
            let sources = workspace?.index.map { LinkRewriter.sources(in: $0, linkingTo: plan.move) } ?? []
            controller.performMove(plan, updating: sources, change: .rename)
            await waitUntil { controller.panels.model.node("guides/planting.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            let expected = readme.replacingOccurrences(
                of: "(guides/setup.md#install)", with: "(guides/planting.md#install)")
            check(read("readme.md") == expected && expected != readme, "list-rename-pair", "links to the note follow it")
            check(read("guides/planting/tips.md") == "[back](../planting.md)\n", "list-rename-pair",
                  "the folder's note links to the renamed note")
            check(read("guides/planting.md") == note, "list-rename-pair", "the note keeps its bytes")
            check(read("guides/setup.md") == nil && read("guides/setup/tips.md") == nil, "list-rename-pair",
                  "the old names are gone")
            check(controller.session.path == "guides/planting.md", "list-rename-pair", "the window follows its note")
            check(!controller.session.isEdited, "list-rename-pair", "the note has no edits after the rename")
            let undo = controller.editor.textView.undoManager
            check(undo?.undoActionName == String(localized: "Rename"), "list-rename-pair", "Undo names the rename")
            undo?.undo()
            await waitUntil { controller.panels.model.node("guides/setup.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(read("readme.md") == readme && read("guides/setup/tips.md") == "[back](../setup.md)\n",
                  "list-rename-pair", "one Undo gives both their names and the links back")
            check(read("guides/planting.md") == nil, "list-rename-pair", "the new names are gone after Undo")
            check(controller.session.path == "guides/setup.md", "list-rename-pair", "the window follows the Undo")
            undo?.redo()
            await waitUntil { controller.panels.model.node("guides/planting.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(read("guides/planting/tips.md") == "[back](../planting.md)\n" && read("readme.md") == expected,
                  "list-rename-pair", "Redo renames both again")
        },
        note("list-move-drop-folder", cleanup: { $0.panels.model.dragEnded() }) { controller in
            await showListRow(controller, "guides/setup.md")
            let model = controller.panels.model
            model.dragging = "guides/setup.md"
            model.dragEntered("compost.md")
            check(model.dropFolder == "", "list-move-drop-folder", "a note row takes the drop into its folder")
            model.dragEntered("guides")
            check(model.dropFolder == nil, "list-move-drop-folder", "the folder the note sits in refuses it")
            model.dragging = "journal"
            check(model.dropFolder(for: "journal") == nil, "list-move-drop-folder", "a folder refuses itself")
            model.dragging = "guides/setup.md"
            model.dragEntered("journal")
            check(model.dropFolder == "journal", "list-move-drop-folder", "another folder takes the drop")
            try? await Task.sleep(for: PanelModel.springDelay + .milliseconds(300))
            check(model.expanded.contains("journal"), "list-move-drop-folder", "a closed folder opens under the drag")
        },
        note("list-move-drop-root", cleanup: { $0.panels.model.dragEnded() }) { controller in
            await showListRow(controller, "guides/setup.md")
            let model = controller.panels.model
            model.dragging = "guides/setup.md"
            model.dragEntered("")
            check(model.dropFolder == "", "list-move-drop-root", "the list outside the rows takes the drop into the root")
            try? await Task.sleep(for: .milliseconds(200))
        },
        note("list-move-sheet", window: { $0.window?.attachedSheet }, cleanup: { endSheet($0) }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.chooseFolder(moving: "guides/setup.md")
            await waitUntil { controller.window?.attachedSheet != nil }
            try? await Task.sleep(for: .milliseconds(300))
            let sheet = controller.window?.attachedSheet
            let typing = sheet?.firstResponder is NSTextView
            check(typing, "list-move-sheet", "the filter field has the keyboard")
        },
        note("list-move-question", window: { $0.window?.attachedSheet }, cleanup: { endSheet($0) }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.move("guides/setup.md", to: "journal")
            await waitUntil { controller.window?.attachedSheet != nil }
            check(controller.window?.attachedSheet != nil, "list-move-question", "moving a linked note asks first")
        },
        note("list-move-refused", window: { $0.window?.attachedSheet }, cleanup: { endSheet($0) }) { controller in
            await showListRow(controller, "guides/setup.md")
            _ = try? workspace?.files?.create(Data("x".utf8), at: "journal/setup.md")
            controller.move("guides/setup.md", to: "journal")
            await waitUntil { controller.window?.attachedSheet != nil }
            check(read("guides/setup.md") != nil, "list-move-refused", "a taken name leaves the note where it is")
        },
        note("list-move-links", "guides/setup.md") { controller in
            await showListRow(controller, "guides/setup.md")
            guard let files = workspace?.files,
                  let plan = try? NoteMove.plan(moving: "guides/setup.md", to: "journal/2026", files: files)
            else { return check(false, "list-move-links", "the move has a plan") }
            let readme = read("readme.md") ?? ""
            let note = read("guides/setup.md") ?? ""
            let sources = workspace?.index.map { LinkRewriter.sources(in: $0, linkingTo: plan.move) } ?? []
            controller.performMove(plan, updating: sources)
            await waitUntil { controller.panels.model.node("journal/2026/setup.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            let expected = readme.replacingOccurrences(
                of: "(guides/setup.md#install)", with: "(journal/2026/setup.md#install)")
            check(read("readme.md") == expected && expected != readme, "list-move-links", "links to the note follow it")
            let moved = note.replacingOccurrences(of: "(../readme.md)", with: "(../../readme.md)")
            check(read("journal/2026/setup.md") == moved, "list-move-links", "the note's own links keep their target")
            check(controller.session.path == "journal/2026/setup.md", "list-move-links", "the window follows its note")
            check(controller.editor.textView.string == moved, "list-move-links", "the window shows the rewritten note")
            check(!controller.session.isEdited, "list-move-links", "the note has no edits after the move")
            let canUndo = controller.editor.textView.undoManager?.canUndo ?? false
            check(canUndo, "list-move-links", "the move can be undone")
            controller.editor.textView.undoManager?.undo()
            await waitUntil { controller.panels.model.node("guides/setup.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(read("readme.md") == readme && read("guides/setup.md") == note, "list-move-links",
                  "Undo puts the note and the links back")
            check(controller.session.path == "guides/setup.md", "list-move-links", "the window follows the Undo")
            check(controller.editor.textView.string == note, "list-move-links", "the window shows the note as it was")
            controller.editor.textView.undoManager?.redo()
            await waitUntil { controller.panels.model.node("journal/2026/setup.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(read("journal/2026/setup.md") == moved && read("readme.md") == expected, "list-move-links",
                  "Redo moves it again")
            check(!controller.session.isEdited, "list-move-links", "the note has no edits after Redo")
        },
        note("list-trash-question", window: { $0.window?.attachedSheet }, cleanup: { endSheet($0) }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.confirmTrash("guides/setup.md", isFolder: false)
            await waitUntil { controller.window?.attachedSheet != nil }
        },
        note("list-trash-folder-question", window: { $0.window?.attachedSheet }, cleanup: { endSheet($0) }) {
            controller in
            await showListRow(controller, "guides/setup.md")
            controller.confirmTrash("journal", isFolder: true)
            await waitUntil { controller.window?.attachedSheet != nil }
        },
        note("list-trash-open-note", "guides/setup.md") { controller in
            // Back leads through compost to the setup guide twice before it is trashed.
            controller.open("compost.md", scrollingTo: nil, newWindow: false)
            controller.open("guides/setup.md", scrollingTo: nil, newWindow: false)
            await showListRow(controller, "guides/setup.md")
            // Removed outright: a snapshot run never fills the Trash.
            controller.moveToTrash("guides/setup.md", using: { try FileManager.default.removeItem(at: $0) })
            await waitUntil { controller.panels.model.node("guides/setup.md") == nil }
            try? await Task.sleep(for: .milliseconds(300))
            let shown = controller.session.path
            print("snapshot: list-trash-open-note: shows \(shown)")
            check(shown == "readme.md", "list-trash-open-note",
                  "the window shows the readme of the folder above, the guide's folder holding no other note")
            check(read("guides/setup.md") == nil, "list-trash-open-note", "the note is gone")
            let behind = controller.session.history.backCount
            check(behind == 1, "list-trash-open-note", "only compost is left behind, found \(behind)")
            controller.goBack()
            check(controller.session.path == "compost.md", "list-trash-open-note", "Back shows compost")
            check(!controller.session.history.canGoBack, "list-trash-open-note", "Back leads nowhere else")
            controller.goForward()
            check(controller.session.path == "readme.md" && !controller.session.history.canGoForward,
                  "list-trash-open-note", "Forward comes back to the readme and no further")
        },
        note("list-trash-open-folder", "journal/2026/day.md", snaps: false) { controller in
            controller.open("compost.md", scrollingTo: nil, newWindow: false)
            controller.open("journal/2026/day.md", scrollingTo: nil, newWindow: false)
            controller.moveToTrash("journal", using: { try FileManager.default.removeItem(at: $0) })
            await waitUntil { controller.panels.model.node("journal") == nil }
            try? await Task.sleep(for: .milliseconds(300))
            let shown = controller.session.path
            let expected = controller.panels.model.tree.first { !$0.isFolder }?.path
            print("snapshot: list-trash-open-folder: shows \(shown)")
            check(shown == expected, "list-trash-open-folder", "the window shows the first note next to the folder")
            let behind = controller.session.history.backCount
            check(behind == 1, "list-trash-open-folder", "only compost is left behind, found \(behind)")
        },
        note("list-trash-far", "journal/2026/day.md", snaps: false) { controller in
            // With no note at the top level, the walk up from the journal finds nothing: the window shows the first
            // note of the list.
            guard let root = workspace?.root else { return check(false, "list-trash-far", "a folder is open") }
            let topNotes = controller.panels.model.tree.filter { !$0.isFolder }.map(\.path)
            for path in topNotes { try? FileManager.default.removeItem(at: root.appendingPathComponent(path)) }
            await waitUntil { !controller.panels.model.tree.contains { !$0.isFolder } }
            controller.moveToTrash("journal", using: { try FileManager.default.removeItem(at: $0) })
            await waitUntil { controller.panels.model.node("journal") == nil }
            try? await Task.sleep(for: .milliseconds(300))
            var listed: [String] = []
            var stack = Array(controller.panels.model.tree.reversed())
            while let node = stack.popLast() {
                if node.isFolder {
                    stack.append(contentsOf: node.children.reversed())
                } else {
                    listed.append(node.path)
                }
            }
            let shown = controller.session.path
            print("snapshot: list-trash-far: shows \(shown)")
            check(!listed.isEmpty, "list-trash-far", "notes are left in other folders")
            check(shown == listed.first, "list-trash-far", "the window shows the first note of the list")
            check(controller.window?.isVisible == true, "list-trash-far", "the window stays open")
            check(workspace?.welcomeWindow?.isVisible != true, "list-trash-far", "the welcome page stays hidden")
        },
        note("list-new-note", cleanup: { $0.panels.renameField?.finish(nil) }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.newNote(in: "guides")
            let path = "guides/" + String(localized: "Untitled") + ".md"
            await waitUntil { controller.panels.renameField?.isHidden == false }
            try? await Task.sleep(for: .milliseconds(300))
            check(controller.session.path == path, "list-new-note", "the new note shows in the window")
            check(controller.panels.renameField?.stringValue == String(localized: "Untitled"), "list-new-note",
                  "its name is edited in place")
        },
        note("list-new-note-named") { controller in
            await showListRow(controller, "guides/setup.md")
            controller.newNote(in: "guides")
            await waitUntil { controller.panels.renameField?.isHidden == false }
            controller.panels.renameField?.finish("Shed")
            await waitUntil { controller.panels.model.node("guides/Shed.md") != nil }
            try? await Task.sleep(for: .milliseconds(300))
            check(controller.session.path == "guides/Shed.md", "list-new-note-named", "the window follows the new name")
        },
        note("list-new-folder", cleanup: { $0.panels.renameField?.finish(nil) }) { controller in
            await showListRow(controller, "guides/setup.md")
            controller.newFolder(in: "guides")
            let path = "guides/" + String(localized: "untitled folder")
            await waitUntil { controller.panels.renameField?.isHidden == false }
            try? await Task.sleep(for: .milliseconds(300))
            check(controller.panels.model.node(path)?.isFolder == true, "list-new-folder", "the empty folder is listed")
        },
        note("list-duplicate") { controller in
            await showListRow(controller, "guides/setup.md")
            controller.duplicate("guides/setup.md")
            let copy = "guides/setup " + String(localized: "copy") + ".md"
            await waitUntil { controller.panels.model.node(copy) != nil }
            try? await Task.sleep(for: .milliseconds(200))
            check(read(copy) == read("guides/setup.md"), "list-duplicate", "the copy has the same bytes")
            check(controller.panels.model.marked == copy, "list-duplicate", "the copy is outlined")
        },
        note("list-copy-link", "journal/2026/day.md", snaps: false) { controller in
            let link = controller.markdownLink(to: "guides/setup.md")
            check(link == "[Setup](../../guides/setup.md)", "list-copy-link", "the link is relative to the window's note")
        },
    ] }

    /// The menu of a list step, closed in its cleanup.
    private static var listMenu: NSMenu?

    private static func closeListMenu() {
        if let menu = listMenu as? NoteListMenu { menu.menuDidClose(menu) }
        listMenu = nil
    }

    /// Adds an image in the folder named after `guides/setup.md`, lists every file, and shows the image's row and
    /// the fixture's image folder.
    private static func showAllFiles(_ controller: NoteWindowController, _ step: String) async {
        guard let png = try? SnapshotFixtures.shapesPNG() else { return check(false, step, "the image is drawn") }
        _ = try? workspace?.files?.createFolder("guides/setup")
        _ = try? workspace?.files?.create(png, at: "guides/setup/photo.png")
        workspace?.itemsChanged(["guides/setup", "guides/setup/photo.png"])
        let model = controller.panels.model
        model.preferences.noteListShowsAllFiles = true
        await waitUntil { model.node("guides/setup/photo.png") != nil }
        await showListRow(controller, "guides/setup/photo.png")
        model.expand("img")
        try? await Task.sleep(for: .milliseconds(300))
        let photo = model.node("guides/setup/photo.png")
        check(photo?.kind == .file && photo?.name == "photo.png", step, "the image shows with its extension")
        check(model.node("guides/setup")?.isFolder == true, step, "the note's image folder shows")
        check(model.node("img/shapes.png")?.kind == .file, step, "files outside note folders show")
        check(model.node("img/linked.png") == nil, step, "a symbolic link never shows")
        check(model.node("guides/setup.md")?.name == "setup", step, "a note shows without its extension")
        check(model.node("guides/setup")?.isSecondary == true && photo?.isSecondary == true, step,
              "the image folder and its image are fainter")
        check(model.node("guides")?.isSecondary == false, step, "a folder with notes keeps its look")
    }

    /// Clicks, double-clicks and presses keys on the row of an image in the note list, through the window's own
    /// event handling, and checks which of them open it. Opening is recorded, never done.
    private static func checkFileClicks(_ controller: NoteWindowController, _ step: String) async {
        await showAllFiles(controller, step)
        let model = controller.panels.model
        let hosting = controller.panels.panelContent(.left)
        guard let window = controller.window else { return check(false, step, "the window shows") }
        let photo = "guides/setup/photo.png"
        let opener = model.onOpenFile
        var opened: [String] = []
        model.onOpenFile = { opened.append($0) }
        defer { model.onOpenFile = opener }
        func click(_ path: String, count: Int) {
            guard let rect = hosting.rows.first(where: { $0.path == path })?.rect else {
                return check(false, step, "the row of \(path) has a frame")
            }
            let point = hosting.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            for number in 1...count {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    guard let event = NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 0, clickCount: number, pressure: 1)
                    else { return }
                    window.sendEvent(event)
                }
            }
        }
        func press(_ keyCode: UInt16, _ characters: String) {
            guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode)
            else { return }
            window.sendEvent(event)
        }
        let settle = { try? await Task.sleep(for: .milliseconds(200)) }

        click(photo, count: 1)
        await settle()
        check(opened.isEmpty, step, "a click on a file does not open it")
        check(model.selected == photo, step, "a click on a file selects it")
        check(window.firstResponder === hosting, step, "the list holds the keyboard after a click on a file")

        let rows = model.rows.map(\.node.path)
        let next = rows.firstIndex(of: photo).map { rows[min($0 + 1, rows.count - 1)] }
        press(125, String(UnicodeScalar(NSDownArrowFunctionKey)!))
        await settle()
        check(model.selected == next && next != photo, step, "↓ selects the next row")
        check(opened.isEmpty && model.current == "guides/setup.md", step, "↓ opens nothing")
        press(126, String(UnicodeScalar(NSUpArrowFunctionKey)!))
        await settle()
        check(model.selected == photo, step, "↑ selects the file again")
        check(opened.isEmpty, step, "↑ opens nothing")

        press(36, "\r")
        await settle()
        check(opened == [photo], step, "Return opens the selected file")
        check(model.selected == photo, step, "the file stays selected after Return")

        press(53, "\u{1b}")
        await settle()
        check(model.selected == nil, step, "Escape ends the selection")
        check(window.firstResponder === controller.editor.textView, step, "Escape gives the keyboard to the text")

        opened = []
        click(photo, count: 2)
        await settle()
        check(opened == [photo], step, "a double click opens the file once")

        click("guides/setup.md", count: 1)
        await settle()
        check(opened == [photo], step, "a click on a note opens nothing outside the app")
        check(model.selected == nil, step, "a click on a note ends the selection")
        check(window.firstResponder === controller.editor.textView, step, "a click on a note gives the keyboard to the text")

        click(photo, count: 1)
        await settle()
        check(model.selected == photo && opened == [photo], step, "the file is selected again, not opened")
    }

    /// Pins the note list and opens the folders holding `path`, so its row shows.
    private static func showListRow(_ controller: NoteWindowController, _ path: String) async {
        await pinPanels(controller, sides: [.left])
        controller.panels.model.expand((path as NSString).deletingLastPathComponent)
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Checks that a secondary click at the middle of the row of `path` finds that row.
    private static func checkRowHit(_ controller: NoteWindowController, _ path: String, _ step: String) {
        let hosting = controller.panels.panelContent(.left)
        guard let frame = hosting.rows.first(where: { $0.path == path })?.rect else {
            return check(false, step, "the row of \(path) has a frame")
        }
        let hit = hosting.row(at: NSPoint(x: frame.midX, y: frame.midY))?.path
        check(hit == path, step, "a secondary click on the row of \(path) targets it")
    }

    /// Adds the folder named after `guides/setup.md` beside it, holding a note that links back to it, and waits
    /// until the index knows that note.
    private static func addSetupFolder() async {
        _ = try? workspace?.files?.createFolder("guides/setup")
        _ = try? workspace?.files?.create(Data("[back](../setup.md)\n".utf8), at: "guides/setup/tips.md")
        workspace?.itemsChanged(["guides/setup", "guides/setup/tips.md"])
        await waitUntil { workspace?.index?.notes["guides/setup/tips.md"] != nil }
    }

    /// Waits for the note window's sheet to finish sliding in, then calms it with `quiet(_:)`.
    private static func settleSheet(_ controller: NoteWindowController) async {
        await waitUntil(seconds: 5) { controller.window?.attachedSheet?.isVisible == true }
        try? await Task.sleep(for: .milliseconds(800))
        await quiet(controller.window?.attachedSheet)
    }

    /// Takes the keyboard away from the sheet's controls and steps the app back if it happens to be in front, so
    /// every run draws the sheet as an inactive window: grey default button, no focus ring, no caret.
    private static func quiet(_ sheet: NSWindow?) async {
        sheet?.makeFirstResponder(nil)
        if NSApp.isActive { NSApp.deactivate() }
        await waitUntil { !NSApp.isActive }
        try? await Task.sleep(for: .milliseconds(500))
    }

    private static func endSheet(_ controller: NoteWindowController) {
        guard let window = controller.window, let sheet = window.attachedSheet else { return }
        window.endSheet(sheet, returnCode: .cancel)
    }

    private static var panels: [Step] { [
        note("panels-floating", "guides/setup.md") { controller in
            openPanels(controller)
        },
        note("panels-floating-night", "guides/setup.md") { controller in
            await look(appearance: .night)
            openPanels(controller)
        },
        note("panels-floating-after-typing", "guides/setup.md") { controller in
            openPanels(controller)
            try? await Task.sleep(for: .milliseconds(300))
            type(" ", in: controller)
            await settle(controller.editor)
            let open = controller.panels.model.leftVisible || controller.panels.model.rightVisible
            print("snapshot: panels-floating-after-typing: panels open \(open)")
        },
        note("panels-pinned", "guides/setup.md") { controller in
            await pinPanels(controller)
        },
        note("panels-pinned-night", "guides/setup.md") { controller in
            await look(appearance: .night)
            await pinPanels(controller)
        },
        note("panels-pinned-after-typing", "guides/setup.md") { controller in
            await pinPanels(controller)
            type(" ", in: controller)
            await settle(controller.editor)
            let open = controller.panels.model.leftVisible && controller.panels.model.rightVisible
            print("snapshot: panels-pinned-after-typing: panels open \(open)")
        },
        // A pinned panel closed with its key stays closed in the next window; one left open opens there.
        note("panels-pinned-closed-new-window", "guides/setup.md", window: { _ in workspace?.windows["compost.md"]?.window }) { controller in
            let step = "panels-pinned-closed-new-window"
            await pinPanels(controller, sides: [.left])
            controller.togglePanel(.left)
            try? await Task.sleep(for: .milliseconds(300))
            let next = await openWindow("compost.md")
            let open = next?.panels.model.isVisible(.left)
            print("snapshot: \(step): note list open in the new window \(open.map { "\($0)" } ?? "no window")")
            check(open == false, step, "the note list opens closed")
        },
        note("panels-pinned-open-new-window", "guides/setup.md", window: { _ in workspace?.windows["compost.md"]?.window }) { controller in
            let step = "panels-pinned-open-new-window"
            await pinPanels(controller, sides: [.left])
            // Typing leaves a pinned panel open.
            type(" ", in: controller)
            await settle(controller.editor)
            let next = await openWindow("compost.md")
            let open = next?.panels.model.isVisible(.left)
            print("snapshot: \(step): note list open in the new window \(open.map { "\($0)" } ?? "no window")")
            check(open == true, step, "the note list opens open")
            check(next?.panels.model.isPinned(.left) == true, step, "the note list is pinned")
        },
        // A floating panel left open, and one hidden by typing, start closed in the next window.
        note("panels-floating-new-window", "guides/setup.md", snaps: false) { controller in
            let step = "panels-floating-new-window"
            openPanels(controller, sides: [.left])
            try? await Task.sleep(for: .milliseconds(300))
            let next = await openWindow("compost.md")
            check(next?.panels.model.isVisible(.left) == false, step, "the floating note list opens closed")
            if let next {
                await pinPanels(next, sides: [.left])
                next.panels.model.onTogglePin?(.left)
                type(" ", in: next)
                await settle(next.editor)
                check(next.panels.model.isVisible(.left) == false, step, "typing hides the floating note list")
                next.panels.model.onTogglePin?(.left)
                let third = await openWindow("readme.md")
                check(third?.panels.model.isVisible(.left) == true, step,
                      "pinned again, it opens open: hiding while typing is not closing")
            }
        },
        note("panels-pinned-minimum", "guides/setup.md") { controller in
            await pinPanels(controller)
            guard let window = controller.window else { return }
            window.setContentSize(NSSize(width: 200, height: 200))
            window.setContentSize(window.contentMinSize)
            await settle(controller.editor)
            print("snapshot: panels-pinned-minimum: content size \(window.contentLayoutRect.size)")
        },
        note("panels-pinned-dragged", "guides/setup.md") { controller in
            await pinPanels(controller)
            controller.window?.setContentSize(NSSize(width: 1200, height: 760))
            try? await Task.sleep(for: .milliseconds(200))
            let panels = controller.panels
            let preferences = panels.model.preferences
            check(panels.edgesHitSplitView, "panels-pinned-dragged", "the pinned panels' edges can be dragged")
            await dragPanelEdge(controller, .left, by: 80)
            await dragPanelEdge(controller, .right, by: -40)
            print("snapshot: panels-pinned-dragged: \(panels.layoutSummary)")
            check(panels.pinnedWidth(.left) == 360 && panels.pinnedWidth(.right) == 320, "panels-pinned-dragged",
                  "dragging the inner edges resizes both panels")
            check(preferences.leftPanelWidth == 360 && preferences.rightPanelWidth == 320, "panels-pinned-dragged",
                  "the widths are kept in the preferences")
            await dragPanelEdge(controller, .left, by: -400)
            check(panels.pinnedWidth(.left) == 200 && panels.model.isVisible(.left), "panels-pinned-dragged",
                  "dragging toward the window edge stops at the minimum and never closes the panel")
            await dragPanelEdge(controller, .left, by: 800)
            let page = panels.pageWidth
            check(panels.pinnedWidth(.left) == 480 && page >= 360, "panels-pinned-dragged",
                  "dragging toward the page stops at the maximum (page \(page))")
            controller.window?.setContentSize(NSSize(width: 1300, height: 760))
            try? await Task.sleep(for: .milliseconds(200))
            check(panels.pinnedWidth(.left) == 480 && panels.pinnedWidth(.right) == 320, "panels-pinned-dragged",
                  "a window resize leaves the panels' widths and changes the page")
            guard let window = controller.window else { return }
            let minimum = window.contentMinSize.width
            check(minimum == 480 + 320 + 360, "panels-pinned-dragged",
                  "the window's minimum holds the page beside both panels (\(minimum))")
            window.setContentSize(NSSize(width: 1200, height: 760))
            try? await Task.sleep(for: .milliseconds(200))
            await dragPanelEdge(controller, .left, by: -160)
            print("snapshot: panels-pinned-dragged: \(panels.layoutSummary)")
            await settle(controller.editor)
        },
        note("panels-pinned-wide-new-window", "guides/setup.md") { controller in
            let preferences = controller.panels.model.preferences
            preferences.leftPanelWidth = 420
            await pinPanels(controller, sides: [.left])
            check(controller.panels.pinnedWidth(.left) == 420, "panels-pinned-wide-new-window",
                  "a pinned panel opens at the kept width")
        },
        note("panels-floating-wide", "guides/setup.md") { controller in
            let preferences = controller.panels.model.preferences
            preferences.leftPanelWidth = 420
            openPanels(controller, sides: [.left])
            try? await Task.sleep(for: .milliseconds(400))
            let hits = controller.panels.edgesHitSplitView
            check(controller.panels.floatingWidth(.left) == 420, "panels-floating-wide",
                  "a floating panel takes the kept width")
            check(!hits, "panels-floating-wide", "no edge resizes while the panels float or are closed")
        },
        note("panels-floating-pointer", "guides/setup.md") { controller in
            let path = "pointer.md"
            let text = "# Pointer\n\n[garden diary](readme.md) opens the diary.\n\n"
                + "Words run on to the right of the panel: [compost](compost.md).\n"
            do { try workspace?.files?.write(Data(text.utf8), to: path) } catch { print("snapshot: \(error)") }
            await waitUntil { controller.panels.model.rows.contains { $0.node.path == path } }
            controller.open(path, scrollingTo: nil, newWindow: false)
            await settle(controller.editor)
            controller.panels.model.preferences.leftPanelWidth = 480
            openPanels(controller, sides: [.left])
            try? await Task.sleep(for: .milliseconds(400))
            let textView = controller.editor.textView
            guard let under = point(textView, of: "garden diary"), let beside = point(textView, of: "compost")
            else { return check(false, "panels-floating-pointer", "the links show") }
            let panel = controller.panels.panelContent(.left)
            let panelFrame = panel.convert(panel.bounds, to: nil)
            let underInWindow = textView.convert(under, to: nil)
            let besideInWindow = textView.convert(beside, to: nil)
            check(panelFrame.contains(underInWindow) && !panelFrame.contains(besideInWindow), "panels-floating-pointer",
                  "one link lies under the floating panel, one beside it")
            NSCursor.iBeam.set()
            movePointer(controller, to: underInWindow)
            check(controller.editor.hoveredLinkIndex == nil, "panels-floating-pointer",
                  "the link under the panel does not react")
            check(NSCursor.current == NSCursor.arrow, "panels-floating-pointer", "the pointer is an arrow over the panel")
            movePointer(controller, to: besideInWindow)
            check(controller.editor.hoveredLinkIndex != nil, "panels-floating-pointer",
                  "the link beside the panel reacts")
            check(NSCursor.current != NSCursor.arrow, "panels-floating-pointer", "the page sets its pointer again")
            movePointer(controller, to: underInWindow)
            check(controller.editor.hoveredLinkIndex == nil, "panels-floating-pointer",
                  "back over the panel, the page lets go of the link")
        },
        note("panels-long-name", "guides/setup.md") { controller in
            let path = "guides/a very long note name about planting the spring beds in the far corner.md"
            do { try workspace?.files?.write(Data("# Spring\n\nSee [setup](setup.md).\n".utf8), to: path) } catch {
                print("snapshot: \(error)")
            }
            await waitUntil { controller.panels.model.rows.contains { $0.node.path == path } }
            await waitUntil { controller.panels.model.backlinks.contains { $0.source == path } }
            await pinPanels(controller)
            try? await Task.sleep(for: .milliseconds(400))
            let listed = controller.panels.model.rows.contains { $0.node.path == path }
            check(listed, "panels-long-name", "the note with a long name is listed")
            checkToolTips(controller, "panels-long-name", truncated: path, whole: "guides/setup.md")
        },
        note("panels-long-name-floating", "guides/setup.md") { controller in
            let path = "guides/a very long note name about planting the spring beds in the far corner.md"
            do { try workspace?.files?.write(Data("# Spring\n\nSee [setup](setup.md).\n".utf8), to: path) } catch {
                print("snapshot: \(error)")
            }
            await waitUntil { controller.panels.model.rows.contains { $0.node.path == path } }
            await waitUntil { controller.panels.model.backlinks.contains { $0.source == path } }
            openPanels(controller)
            try? await Task.sleep(for: .milliseconds(400))
            checkToolTips(controller, "panels-long-name-floating", truncated: path, whole: "guides/setup.md")
        },
        note("panels-unpinned-left", "guides/setup.md") { controller in
            await pinPanels(controller)
            controller.panels.model.onTogglePin?(.left)
            await settle(controller.editor)
        },
        note("panels-overflow", "guides/setup.md", cleanup: { $0.panels.maximumWindowWidth = nil }) { controller in
            guard let window = controller.window else { return }
            await pinPanelsClosed(controller)
            window.setContentSize(NSSize(width: 700, height: 760))
            controller.panels.maximumWindowWidth = 700
            openPanels(controller)
            try? await Task.sleep(for: .milliseconds(300))
            let width = window.contentLayoutRect.width
            print("snapshot: panels-overflow: at width \(width): \(controller.panels.placementSummary)")
        },
        note("panels-overflow-room", "guides/setup.md", cleanup: { $0.panels.maximumWindowWidth = nil }) {
            controller in
            guard let window = controller.window else { return }
            await pinPanelsClosed(controller)
            window.setContentSize(NSSize(width: 700, height: 760))
            controller.panels.maximumWindowWidth = 700
            openPanels(controller)
            try? await Task.sleep(for: .milliseconds(300))
            controller.panels.maximumWindowWidth = nil
            window.setContentSize(NSSize(width: 1000, height: 760))
            try? await Task.sleep(for: .milliseconds(300))
            let width = window.contentLayoutRect.width
            print("snapshot: panels-overflow-room: at width \(width): \(controller.panels.placementSummary)")
        },
        note("panels-column-keeps-top-line", "long.md") { controller in
            let text = controller.editor.textView.string as NSString
            let middle = text.range(of: "\n", range: NSRange(location: text.length / 2, length: text.length / 2))
            controller.editor.scroll(to: .location(NoteLocation(
                path: "long.md", selection: text.length, scrollOffset: middle.location + 1)))
            try? await Task.sleep(for: .milliseconds(200))
            let before = controller.editor.currentLocation().scrollOffset
            await pinPanels(controller, sides: [.left])
            try? await Task.sleep(for: .milliseconds(600))
            let after = controller.editor.currentLocation().scrollOffset
            print("snapshot: panels-column-keeps-top-line: first visible character \(before), then \(after)")
        },
        note("panels-follow-navigation", "guides/setup.md") { controller in
            await pinPanels(controller, sides: [.left])
            let model = controller.panels.model
            model.toggleFolder("guides")
            controller.navigate(to: "journal/2026/day.md", fragment: nil, newWindow: false)
            await settle(controller.editor)
            let journal = model.expanded.isSuperset(of: ["journal", "journal/2026"])
            check(journal, "panels-follow-navigation", "following a link opens the note's folders")
            controller.goBack()
            await settle(controller.editor)
            let guides = model.expanded.contains("guides")
            check(guides, "panels-follow-navigation", "going back opens the note's folder again")
            try? await Task.sleep(for: .milliseconds(300))
        },
        note("panels-follow-closed", "readme.md") { controller in
            controller.navigate(to: "journal/2026/day.md", fragment: nil, newWindow: false)
            await settle(controller.editor)
            openPanels(controller, sides: [.left])
            try? await Task.sleep(for: .milliseconds(400))
            let open = controller.panels.model.expanded.isSuperset(of: ["journal", "journal/2026"])
            check(open, "panels-follow-closed", "the note's folders are open when the list opens")
        },
        note("panels-follow-scroll", "blocks.md") { controller in
            guard let window = controller.window else { return }
            window.setContentSize(NSSize(width: 900, height: 360))
            await pinPanels(controller, sides: [.left])
            try? await Task.sleep(for: .milliseconds(300))
            controller.navigate(to: "wide-table.md", fragment: nil, newWindow: false)
            await settle(controller.editor)
            try? await Task.sleep(for: .milliseconds(400))
            let after = noteListScrollOffset(window)
            check(after > 0, "panels-follow-scroll", "the list scrolls to the note opened below it (offset \(after))")
            controller.goBack()
            await settle(controller.editor)
            try? await Task.sleep(for: .milliseconds(400))
            let back = noteListScrollOffset(window)
            check(back < after, "panels-follow-scroll", "going back scrolls up to the note (offset \(back))")
        },
        note("panels-scaled", "journal/2026/day.md") { controller in
            await look(scale: 1.6)
            await pinPanels(controller)
            let size = controller.panels.model.fonts.type.size
            check(size > 20, "panels-scaled", "panel text follows the text size (\(size) pt)")
        },
    ] + ThemeName.allCases.flatMap { name in
        [Appearance.day, .night].flatMap { appearance in
            [true, false].map { pinned in
                note("panels-look-\(name.rawValue)-\(appearance.rawValue)-\(pinned ? "pinned" : "floating")",
                     "journal/2026/day.md") { controller in
                    await look(theme: name, appearance: appearance)
                    if pinned { await pinPanels(controller) } else { openPanels(controller) }
                    try? await Task.sleep(for: .milliseconds(400))
                }
            }
        }
    } }

    private static var search: [Step] { [
        note("search-pinned", "guides/setup.md") { controller in
            await pinPanels(controller, sides: [.left])
            await searchNotes(controller, "WATER")
            checkSearch(controller, "search-pinned")
            controller.panels.searchField.onMove?(1)
            controller.panels.searchField.onMove?(1)
            let second = controller.panels.model.searchSelection
            check(second == controller.panels.model.shownSearchPicks.dropFirst().first, "search-pinned",
                  "↓ twice chooses the second match")
            try? await Task.sleep(for: .milliseconds(200))
        },
        note("search-pinned-night", "guides/setup.md") { controller in
            await look(appearance: .night)
            await pinPanels(controller, sides: [.left])
            await searchNotes(controller, "soil")
            checkSearch(controller, "search-pinned-night")
        },
        note("search-floating", "guides/setup.md") { controller in
            await searchNotes(controller, "garden")
            checkSearch(controller, "search-floating")
            check(controller.panels.floatingWidth(.left) > 0, "search-floating", "the note list floats")
        },
        note("search-no-matches", "guides/setup.md") { controller in
            await pinPanels(controller, sides: [.left])
            await searchNotes(controller, "zzqx")
            let model = controller.panels.model
            check(model.searchFinished && model.searchResults.isEmpty, "search-no-matches", "no note matches")
        },
        note("search-open-match", "readme.md") { controller in
            await pinPanels(controller, sides: [.left])
            await searchNotes(controller, "spade")
            let model = controller.panels.model
            guard let result = model.searchResults.first(where: { $0.path == "guides/setup.md" }) else {
                return check(false, "search-open-match", "the setup guide matches")
            }
            let target = model.shownSearchPicks.firstIndex { $0.path == "guides/setup.md" } ?? 0
            for _ in 0...target { controller.panels.searchField.onMove?(1) }
            controller.panels.searchField.onReturn?()
            await waitUntil { controller.session.path == "guides/setup.md" }
            await settle(controller.editor)
            try? await Task.sleep(for: .milliseconds(200))
            let textView = controller.editor.textView
            let selected = (textView.string as NSString).substring(with: textView.selectedRange())
            check(controller.session.path == "guides/setup.md", "search-open-match", "Return opens the note")
            check(textView.selectedRange() == result.matches[0].range.nsRange && selected == "spade", "search-open-match",
                  "the match is selected: \"\(selected)\"")
            check(controller.panels.searchField.isEditing, "search-open-match", "the field keeps the keyboard")
            check(controller.session.history.canGoBack, "search-open-match", "the history can go back")
        },
        note("search-escape", "guides/setup.md", snaps: false) { controller in
            await pinPanels(controller, sides: [.left])
            await searchNotes(controller, "water")
            controller.panels.searchField.onEscape?()
            try? await Task.sleep(for: .milliseconds(200))
            let model = controller.panels.model
            check(!model.searching && model.searchText.isEmpty && model.searchResults.isEmpty, "search-escape",
                  "Escape ends the search")
            check(model.leftVisible, "search-escape", "the pinned note list stays")
            check(controller.window?.firstResponder === controller.editor.textView, "search-escape",
                  "the keyboard goes back to the text")
            await searchNotes(controller, "water")
            controller.panels.searchField.stringValue = "  "
            controller.panels.searchField.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
            check(model.searching && model.searchQuery == nil, "search-escape", "a blank query shows the note list")
            controller.togglePanel(.left)
            controller.togglePanel(.left)
            check(!model.searching, "search-escape", "⌘1 opens the note list")
        },
        note("search-unsaved-text", "guides/setup.md", snaps: false) { controller in
            type("unsavedword ", in: controller)
            await settle(controller.editor)
            await searchNotes(controller, "unsavedword")
            let paths = controller.panels.model.searchResults.map(\.path)
            check(paths == ["guides/setup.md"], "search-unsaved-text", "the edited text is searched: \(paths)")
        },
    ] }

    /// Notes with tags in their front matter, written into the fixture by the tags steps.
    private static let taggedNotes: [String: String] = [
        "guides/beds.md": "---\ntags: [garden, Beds]\n---\n\n# Beds\n\nNorth and south.\n",
        "guides/seeds.md": "---\ntitle: Seeds\ntags:\n  - garden\n  - seeds\n---\n\n# Seeds\n",
        "frost.md": "---\ntags: garden, weather\n---\n\n# Frost\n",
        "journal/2026/rain.md": "---\ntags: [weather, \"rainy day\"]\n---\n\n# Rain\n",
    ]

    /// Writes the tagged notes and waits for the index to list their tags.
    private static func writeTaggedNotes(_ controller: NoteWindowController) async {
        for (path, text) in taggedNotes { write(text, to: path) }
        await waitUntil(seconds: 5) { controller.panels.model.tags.count == 5 }
    }

    /// Checks the list of tags the tagged notes give.
    private static func checkTags(_ controller: NoteWindowController, _ step: String) {
        let model = controller.panels.model
        let names = model.tags.map(\.name)
        let counts = model.tags.map(\.count)
        print("snapshot: \(step): tags \(names) \(counts)")
        check(model.showingTags && model.leftVisible && !model.searching, step, "the left panel shows the tags")
        check(names == ["Beds", "garden", "rainy day", "seeds", "weather"], step, "tags sorted by name")
        check(counts == [1, 3, 1, 1, 2], step, "each tag counts its notes")
    }

    /// Shows the notes of `tag` and checks them.
    private static func selectTag(_ controller: NoteWindowController, _ tag: String, _ step: String) async {
        let model = controller.panels.model
        guard let found = model.tags.first(where: { $0.name == tag }) else {
            return check(false, step, "the tag \(tag) is listed")
        }
        model.selectTag(found)
        try? await Task.sleep(for: .milliseconds(300))
        print("snapshot: \(step): \(tag) lists \(model.taggedNotes)")
        check(model.selectedTag == found, step, "the tag is chosen")
    }

    private static var tags: [Step] { [
        note("tags-pinned", "compost.md") { controller in
            await writeTaggedNotes(controller)
            await pinPanels(controller, sides: [.left])
            controller.toggleTags()
            try? await Task.sleep(for: .milliseconds(300))
            checkTags(controller, "tags-pinned")
        },
        note("tags-notes", "compost.md") { controller in
            await writeTaggedNotes(controller)
            await pinPanels(controller, sides: [.left])
            controller.toggleTags()
            controller.panels.model.onOpen?("guides/beds.md", nil, false)
            await waitUntil { controller.session.path == "guides/beds.md" }
            await selectTag(controller, "garden", "tags-notes")
            let notes = controller.panels.model.taggedNotes
            check(notes == ["frost.md", "guides/beds.md", "guides/seeds.md"], "tags-notes", "the notes in path order")
            check(controller.session.history.canGoBack, "tags-notes", "opening a note goes into the history")
            check(controller.panels.model.showingTags, "tags-notes", "the tag stays chosen after opening a note")
        },
        note("tags-notes-night", "compost.md") { controller in
            await look(appearance: .night)
            await writeTaggedNotes(controller)
            await pinPanels(controller, sides: [.left])
            controller.toggleTags()
            await selectTag(controller, "weather", "tags-notes-night")
        },
        note("tags-pinned-night", "compost.md") { controller in
            await look(appearance: .night)
            await writeTaggedNotes(controller)
            await pinPanels(controller, sides: [.left])
            controller.toggleTags()
            try? await Task.sleep(for: .milliseconds(300))
            checkTags(controller, "tags-pinned-night")
        },
        note("tags-floating", "compost.md") { controller in
            await writeTaggedNotes(controller)
            controller.toggleTags()
            try? await Task.sleep(for: .milliseconds(400))
            checkTags(controller, "tags-floating")
            check(controller.panels.floatingWidth(.left) > 0, "tags-floating", "the panel floats")
        },
        note("tags-empty", "compost.md") { controller in
            await pinPanels(controller, sides: [.left])
            controller.toggleTags()
            await waitUntil { controller.panels.model.tagsRead }
            try? await Task.sleep(for: .milliseconds(300))
            let model = controller.panels.model
            check(model.showingTags && model.tags.isEmpty && model.tagsRead, "tags-empty", "no note has tags")
        },
        note("tags-keys", "compost.md", snaps: false) { controller in
            let model = controller.panels.model
            await writeTaggedNotes(controller)
            await pinPanels(controller, sides: [.left])
            await searchNotes(controller, "water")
            controller.toggleTags()
            check(model.showingTags && !model.searching, "tags-keys", "⌘3 ends a search and shows the tags")
            await selectTag(controller, "garden", "tags-keys")
            let escaped = controller.editor.textView.onEscape?() ?? false
            check(escaped && model.selectedTag == nil && model.showingTags && model.leftVisible, "tags-keys",
                  "Escape goes back from a tag's notes to the tags")
            controller.togglePanel(.left)
            check(!model.showingTags && model.leftVisible, "tags-keys", "⌘1 shows the note list and keeps it open")
            model.onToggleTags?()
            check(model.showingTags, "tags-keys", "the header button shows the tags")
            model.onToggleTags?()
            check(!model.showingTags && model.leftVisible, "tags-keys", "the header button shows the note list again")
            controller.toggleTags()
            controller.toggleTags()
            check(!model.leftVisible, "tags-keys", "⌘3 closes the panel while it shows the tags")
            controller.togglePanel(.left)
            check(model.leftVisible && !model.showingTags, "tags-keys", "⌘1 opens the panel on the note list")
            controller.toggleTags()
            await selectTag(controller, "seeds", "tags-keys")
            write("# Seeds\n", to: "guides/seeds.md")
            await waitUntil(seconds: 5) { model.tags.count == 4 }
            let names = model.tags.map(\.name)
            check(names == ["Beds", "garden", "rainy day", "weather"], "tags-keys", "tags follow a changed note: \(names)")
            check(model.selectedTag == nil, "tags-keys", "a tag no note carries goes back to the tags")
            let garden = model.tags.first { $0.name == "garden" }?.count
            check(garden == 2, "tags-keys", "counts follow a changed note")
        },
    ] }

    /// Opens the search in the note list and types `query` in its field, then waits for the search to end.
    private static func searchNotes(_ controller: NoteWindowController, _ query: String) async {
        controller.showSearch()
        let field = controller.panels.searchField
        field.stringValue = query
        field.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        await waitUntil { controller.panels.model.searchFinished }
        try? await Task.sleep(for: .milliseconds(300))
        // As after typing: the caret at the end, nothing selected.
        field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
    }

    /// Checks the search field and the results of a search with matches.
    private static func checkSearch(_ controller: NoteWindowController, _ step: String) {
        let model = controller.panels.model
        let field = controller.panels.searchField
        let hosting = controller.panels.panelContent(.left)
        let matches = model.searchResults.reduce(0) { $0 + $1.matches.count }
        print("snapshot: \(step): \(model.searchResults.count) notes, \(matches) matches, field \(field.frame) in \(hosting.bounds.size)")
        check(model.searchFinished && !model.searchResults.isEmpty, step, "notes match")
        let sorted = model.searchResults.map(\.path) == model.searchResults.map(\.path).sorted()
        check(sorted, step, "notes are in path order")
        check(!field.isHidden && hosting.bounds.contains(field.frame) && field.frame.width > 80, step,
              "the field shows inside the panel")
        check(field.isEditing, step, "the field holds the keyboard")
        let highlighted = model.searchResults.allSatisfy { result in
            result.matches.allSatisfy { match in
                let text = match.excerpt.text as NSString
                let shown = text.substring(with: NSRange(match.excerpt.highlight))
                return shown.compare(model.searchText, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
        check(highlighted, step, "each excerpt marks the matched text")
    }

    private static var quickOpen: [Step] { [
        note("quick-open") { controller in
            showQuickOpen(controller, query: "se")
            print("snapshot: quick-open: \"se\" lists \(controller.quickOpen.resultPaths)")
        },
        note("quick-open-night") { controller in
            await look(appearance: .night)
            showQuickOpen(controller, query: "se")
        },
        note("quick-open-no-match") { controller in
            showQuickOpen(controller, query: "zzz")
        },
        note("quick-open-empty-query") { controller in
            showQuickOpen(controller, query: "")
            print("snapshot: quick-open-empty-query: lists first \(controller.quickOpen.resultPaths.prefix(4))")
        },
        note("quick-open-second-row") { controller in
            showQuickOpen(controller, query: "")
            controller.quickOpen.moveSelection(by: 1)
        },
        note("quick-open-small-window") { controller in
            guard let window = controller.window else { return }
            window.setContentSize(NSSize(width: 200, height: 200))
            window.setContentSize(window.contentMinSize)
            await settle(controller.editor)
            showQuickOpen(controller, query: "se")
            print("snapshot: quick-open-small-window: in \(window.contentLayoutRect.size)")
        },
    ] }

    private static var watching: [Step] { [
        note("watch-reloaded") { controller in
            let text = controller.editor.textView.string + "\nAdded from outside.\n"
            write(text, to: "readme.md")
            await waitUntil { controller.editor.textView.string == text }
            await settle(controller.editor)
            controller.editor.textView.scrollToEndOfDocument(nil)
            try? await Task.sleep(for: .milliseconds(200))
            let shown = controller.editor.textView.string == text
            let notice = controller.session.diskNotice?.text ?? "none"
            print("snapshot: watch-reloaded: shown \(shown), edited \(controller.session.isEdited), notice \(notice)")
        },
        note("notice-changed-on-disk") { controller in
            await changeWhileEdited(controller)
            let notice = controller.session.diskNotice?.text ?? "none"
            print("snapshot: notice-changed-on-disk: \(notice) with \(controller.editor.noticeBar.actionTitles)")
        },
        note("notice-used-file-on-disk") { controller in
            await changeWhileEdited(controller)
            // Typing and the click are separate events in use; an event lets the typing's undo group close.
            await passEvent()
            controller.editor.noticeBar.press(String(localized: "Use the File on Disk"))
            await settle(controller.editor)
            let text = controller.editor.textView.string
            let action = controller.editor.textView.undoManager?.undoActionName ?? ""
            print("snapshot: notice-used-file-on-disk: \(text.debugDescription), edited \(controller.session.isEdited), undo \"\(action)\"")
        },
        note("notice-undone") { controller in
            await changeWhileEdited(controller)
            await passEvent()
            controller.editor.noticeBar.press(String(localized: "Use the File on Disk"))
            await settle(controller.editor)
            controller.editor.textView.undoManager?.undo()
            await settle(controller.editor)
            let typed = controller.editor.textView.string.contains("Typed before the change.")
            print("snapshot: notice-undone: typed text back \(typed), edited \(controller.session.isEdited)")
        },
        note("notice-kept-my-text") { controller in
            type(" Mine.", in: controller)
            let mine = controller.editor.textView.string
            write("Theirs.\n", to: "readme.md")
            await waitUntil { controller.session.diskNotice != nil }
            controller.editor.noticeBar.press(String(localized: "Keep My Text"))
            controller.save()
            let notice = controller.session.diskNotice?.text ?? "none"
            print("snapshot: notice-kept-my-text: file holds it \(read("readme.md") == mine), notice \(notice)")
        },
        note("notice-save-refused") { controller in
            type(" Unsaved.", in: controller)
            write("Written just before the save.\n", to: "readme.md")
            // Saved before the file event arrives.
            let saved = controller.save()
            let kept = read("readme.md") == "Written just before the save.\n"
            let notice = controller.session.diskNotice?.text ?? "none"
            print("snapshot: notice-save-refused: saved \(saved), file kept theirs \(kept), notice \(notice)")
            try? await Task.sleep(for: .milliseconds(1000))
        },
        note("notice-unreadable-change", cleanup: { controller in
            let mine = controller.editor.textView.string
            controller.editor.noticeBar.press(String(localized: "Keep My Text"))
            let saved = controller.save()
            print("snapshot: notice-unreadable-change: kept and saved \(saved), file holds it \(read("readme.md") == mine)")
        }) { controller in
            type(" Edited again.", in: controller)
            let large = Data(repeating: UInt8(ascii: "x"), count: RepositoryFiles.defaultMaxSize + 1)
            do { try workspace?.files?.write(large, to: "readme.md") } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice != nil }
            let notice = controller.session.diskNotice?.text ?? "none"
            print("snapshot: notice-unreadable-change: \(notice) with \(controller.editor.noticeBar.actionTitles), edited \(controller.session.isEdited)")
        },
        note("notice-removed", cleanup: { controller in
            controller.save()
            print("snapshot: notice-removed: saving wrote the note again \(read("readme.md") != nil)")
        }) { controller in
            await remove("readme.md", from: controller)
        },
        note("notice-removed-night") { controller in
            await look(appearance: .night)
            await remove("readme.md", from: controller)
        },
        note("notice-folder-unavailable", cleanup: { controller in
            guard let root = workspace?.root else { return }
            let moved = root.deletingLastPathComponent().appendingPathComponent("fixture-moved")
            do { try FileManager.default.moveItem(at: moved, to: root) } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice == nil }
            let notice = controller.session.diskNotice?.text ?? "none"
            print("snapshot: notice-folder-unavailable: back, notice \(notice), editable \(controller.editor.textView.isEditable)")
        }) { controller in
            guard let root = workspace?.root else { return }
            let moved = root.deletingLastPathComponent().appendingPathComponent("fixture-moved")
            do { try FileManager.default.moveItem(at: root, to: moved) } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.diskNotice != nil }
            let notice = controller.session.diskNotice?.text ?? "none"
            print("snapshot: notice-folder-unavailable: \(notice), editable \(controller.editor.textView.isEditable)")
            controller.open("blocks.md", scrollingTo: nil, newWindow: false)
            controller.goBack()
            print("snapshot: notice-folder-unavailable: still shows \(controller.session.path), can leave \(controller.canLeaveNote)")
        },
        note("renamed-letter-case") { controller in
            guard let root = workspace?.root else { return }
            let from = root.appendingPathComponent("readme.md"), to = root.appendingPathComponent("Readme.md")
            do { try FileManager.default.moveItem(at: from, to: to) } catch { print("snapshot: \(error)") }
            await waitUntil { controller.session.path == "Readme.md" }
            print("snapshot: renamed-letter-case: shows \(controller.session.path), title \(controller.window?.title ?? "")")
        },
    ] }

    private static var encodings: [Step] { [
        note("other-encoding", "latin.md") { controller in
            let shows = controller.editor.textView.string.contains("señora’s shed: 5 €")
            let notice = controller.session.notice?.text ?? "none"
            print("snapshot: other-encoding: \(notice), editable \(controller.editor.textView.isEditable), decoded \(shows), buttons \(controller.editor.noticeBar.actionTitles)")
            // Saving a note in another encoding never writes it.
            let before = try? workspace?.files?.read("latin.md")
            controller.save()
            let after = try? workspace?.files?.read("latin.md")
            print("snapshot: other-encoding: saving left the file untouched \(before == after)")
        },
        note("other-encoding-converted", "latin.md") { controller in
            let shown = controller.editor.textView.string
            controller.editor.noticeBar.press(String(localized: "Convert to UTF-8"))
            await settle(controller.editor)
            let utf8 = (try? workspace?.files?.read("latin.md")) == Data(shown.utf8)
            let bar = controller.editor.noticeBar.isHidden ? "hidden" : "shown"
            print("snapshot: other-encoding-converted: UTF-8 on disk \(utf8), editable \(controller.editor.textView.isEditable), bar \(bar)")
        },
    ] }

    /// Images pasted and dropped on a page, the folder setting, and an image address that is not an image.
    private static var imageAdding: [Step] {
        let choices: [(String, ImageFolderChoice, String?)] = [
            ("named", .namedAfterNote, nil), ("beside", .besideNote, nil), ("subfolder", .subfolder, nil),
            ("repository", .repositoryFolder, "static/pictures"), ("invalid", .subfolder, "../outside"),
        ]
        let settings = choices.flatMap { name, choice, typed in
            [Appearance.day, .night].map { appearance in
                let step = "settings-editor-\(name)-\(appearance.rawValue)"
                return app(step, window: { appDelegate?.settings?.window }) {
                    await look(appearance: appearance)
                    workspace?.preferences.imageFolder = choice
                    if choice == .subfolder { workspace?.preferences.imageSubfolder = typed }
                    if choice == .repositoryFolder { workspace?.preferences.imageRepositoryFolder = typed }
                    await showSettings(.editor, step: step)
                }
            }
        }
        return settings + [
            // A pasted screenshot and a file dropped from outside the folder: both copied into the folder named
            // after the note, one link each; the caret on the pasted link reveals it while the dropped image renders.
            note("image-paste-drop", "images.md") { controller in
                guard let files = workspace?.files, let png = try? SnapshotFixtures.shapesPNG() else { return }
                let board = NSPasteboard(name: NSPasteboard.Name("ancla-snapshot-\(UUID().uuidString)"))
                defer { board.releaseGlobally() }
                board.clearContents()
                board.setData(png, forType: .png)
                let textView = controller.editor.textView
                let end = (textView.string as NSString).length
                controller.insertImages(
                    PasteboardImages.classify(board, isDrop: false), receivers: [], at: NSRange(location: end, length: 0))
                let outside = FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-drop-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: outside) }
                try? FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
                let dropped = outside.appendingPathComponent("garden plan.png")
                try? png.write(to: dropped)
                let paragraph = (textView.string as NSString).range(of: "The same drawing")
                controller.insertImages(.files([dropped]), receivers: [], at: NSRange(location: paragraph.location, length: 0))
                let names = (try? files.names(in: "images").sorted()) ?? []
                check(names.count == 2, "image-paste-drop", "two files in images/, found \(names)")
                let text = textView.string
                check(text.contains("![garden plan](images/garden%20plan.png)"), "image-paste-drop", "dropped link")
                check(text.contains("](images/image-"), "image-paste-drop", "pasted link")
                // One Undo takes the drop back, file and link; Redo puts both back.
                textView.undoManager?.undo()
                let undone = !textView.string.contains("garden%20plan") && (try? files.kind(of: "images/garden plan.png")) == nil
                check(undone, "image-paste-drop", "undo removed the dropped link and file")
                textView.undoManager?.redo()
                let redone = textView.string.contains("garden%20plan") && (try? files.read("images/garden plan.png")) == png
                check(redone, "image-paste-drop", "redo restored them")
                await waitUntil {
                    controller.editor.index?.links.contains { $0.resolution.targetPath == "images/garden plan.png" } == true
                }
                try? await Task.sleep(for: .milliseconds(600))
                await show(controller, from: "![garden plan]", caret: "](images/image-")
                await settle(controller.editor)
            },
            note("image-link-only", "images.md") { controller in
                let board = NSPasteboard(name: NSPasteboard.Name("ancla-snapshot-\(UUID().uuidString)"))
                defer { board.releaseGlobally() }
                board.clearContents()
                let item = NSPasteboardItem()
                item.setString("https://example.com/garden.png", forType: .URL)
                item.setString("https://example.com/garden.png", forType: .string)
                board.writeObjects([item])
                let before = controller.editor.textView.string
                let content = PasteboardImages.classify(board, isDrop: true)
                controller.insertImages(content, receivers: [], at: NSRange(location: 0, length: 0))
                let unchanged = controller.editor.textView.string == before
                check(content == .linkOnly && unchanged, "image-link-only", "nothing inserted")
                let shown = controller.editor.passingNotice != nil && !controller.editor.noticeBar.isHidden
                check(shown, "image-link-only", "the notice shows")
                await settle(controller.editor)
            },
        ]
    }

    private static var looks: [Step] {
        [
            // The terminal command's link, written for where this bundle is; Copy is never pressed.
            app("settings-general-day", window: { appDelegate?.settings?.window }) {
                await showSettings(.general, step: "settings-general-day")
            },
            app("settings-general-night", window: { appDelegate?.settings?.window }) {
                await look(appearance: .night)
                await showSettings(.general, step: "settings-general-night")
            },
            // An app run from the temporary copy macOS makes of a download shows how to install it, no command.
            app("settings-general-translocated", window: { appDelegate?.settings?.window }) {
                shownAppURL = URL(fileURLWithPath: "/private/var/folders/xy/abc123/T/AppTranslocation/0A1B2C3D/d/Ancla.app")
                await showSettings(.general, step: "settings-general-translocated")
            },
            app("settings-appearance-day", window: { appDelegate?.settings?.window }) {
                await showSettings(.appearance, step: "settings-appearance-day")
            },
            app("settings-appearance-night", window: { appDelegate?.settings?.window }) {
                await look(appearance: .night)
                await showSettings(.appearance, step: "settings-appearance-night")
            },
            app("settings-saving-day", window: { appDelegate?.settings?.window }) {
                await showSettings(.saving, step: "settings-saving-day")
            },
            app("settings-saving-night", window: { appDelegate?.settings?.window }) {
                await look(appearance: .night)
                await showSettings(.saving, step: "settings-saving-night")
            },
            // The pause, its label with it, dims with automatic saving off.
            app("settings-saving-autosave-off", window: { appDelegate?.settings?.window }) {
                workspace?.preferences.autoSave = false
                await showSettings(.saving, step: "settings-saving-autosave-off")
            },
            app("settings-saving-autosave-off-night", window: { appDelegate?.settings?.window }) {
                await look(appearance: .night)
                workspace?.preferences.autoSave = false
                await showSettings(.saving, step: "settings-saving-autosave-off-night")
            },
            // With no folder open, the Git pane holds the initial branch only.
            app("settings-git-day", window: { appDelegate?.settings?.window }) {
                await showSettings(.git, step: "settings-git-day")
            },
            app("settings-git-night", window: { appDelegate?.settings?.window }) {
                await look(appearance: .night)
                await showSettings(.git, step: "settings-git-night")
            },
            // An illegal branch name keeps its longer note under the field.
            app("settings-git-branch-invalid", window: { appDelegate?.settings?.window }) {
                workspace?.preferences.initialBranch = "two words"
                await showSettings(.git, step: "settings-git-branch-invalid")
            },
            // Every pane keeps the window's width and the control column's edge, takes no focus as it comes in, and
            // the window reopens on the pane shown last.
            app("settings-switch", window: { appDelegate?.settings?.window }) {
                await showSettings(.appearance, step: "settings-switch")
                guard let controller = appDelegate?.settings, let window = controller.window else {
                    return check(false, "settings-switch", "the window opens")
                }
                let width = window.frame.width
                var heights: [String] = []
                for pane in SettingsPane.shown {
                    controller.select(pane)
                    try? await Task.sleep(for: .milliseconds(400))
                    let same = window.frame.width == width
                    check(same, "settings-switch", "\(pane.rawValue) keeps the width \(width), has \(window.frame.width)")
                    checkNoFocus(window, "settings-switch \(pane.rawValue)")
                    heights.append("\(pane.rawValue) \(Int(window.frame.height)) \"\(window.title)\"")
                }
                controller.select(.saving)
                controller.close()
                appDelegate?.showSettings(nil)
                try? await Task.sleep(for: .milliseconds(400))
                let reopened = controller.pane == .saving
                check(reopened, "settings-switch", "reopens on the pane shown last")
                print("snapshot: settings-switch: width \(Int(width)), heights \(heights.joined(separator: ", "))")
            },
        ] + ThemeName.allCases.flatMap { name in
            [Appearance.day, .night].map { appearance in
                note("theme-\(name.rawValue)-\(appearance.rawValue)") { _ in
                    await look(theme: name, appearance: appearance)
                }
            }
        } + ThemeName.allCases.filter { $0 != .typewriter }.map { name in
            note("theme-\(name.rawValue)-blocks", "blocks.md") { _ in await look(theme: name) }
        } + [0.8, 1.5, 2].map { scale in
            note("text-scale-\(Int((scale * 100).rounded()))") { _ in await look(scale: scale) }
        }
    }

    // MARK: - Math

    /// The example note of formulas in every theme, by day and by night, then its later parts, a display block
    /// with the caret in it, a narrow page and twice the text size. Each step checks that the text is the file's,
    /// unchanged, and that every drawn formula is offered to assistive apps with its TeX.
    private static var math: [Step] {
        let themes = ThemeName.allCases.flatMap { name in
            [Appearance.day, .night].map { appearance in
                note("math-\(name.rawValue)-\(appearance.rawValue)", "math-examples.md") { controller in
                    await look(theme: name, appearance: appearance)
                    controller.editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
                    await settle(controller.editor)
                    checkMath(controller, "math-\(name.rawValue)-\(appearance.rawValue)")
                }
            }
        }
        let parts: [(String, String, String?, Appearance)] = [
            ("math-display", "## Display", nil, .day), ("math-shapes", "Greek:", nil, .day),
            ("math-shapes-night", "Greek:", nil, .night), ("math-notation", "Accents:", nil, .day),
            ("math-invalid", "## Not math", nil, .day), ("math-caret-in-display", "## Display", "\\frac{a}{b} +", .day),
        ]
        return themes + parts.map { name, from, caret, appearance in
            note(name, "math-examples.md") { controller in
                await look(appearance: appearance)
                await show(controller, from: from, caret: caret)
                checkMath(controller, name)
                if caret != nil {
                    let frames = controller.editor.textView.editingFrames.count
                    check(frames == 1, name, "1 frame drawn, found \(frames)")
                }
            }
        } + [
            note("math-narrow", "math-examples.md") { controller in
                await narrow(controller)
                await show(controller, from: "Unicode:", caret: nil)
                checkMath(controller, "math-narrow")
            },
            note("math-text-scale-200", "math-examples.md") { controller in
                await look(scale: 2)
                await show(controller, from: "## Display", caret: nil)
                checkMath(controller, "math-text-scale-200")
            },
        ]
    }

    /// Checks that the page shows the note's file as it is and that the formulas drawn on it are offered to
    /// assistive apps, each labelled with TeX from the note.
    private static func checkMath(_ controller: NoteWindowController, _ step: String) {
        let editor = controller.editor
        let text = editor.textView.string
        let file = controller.session.onDisk.map { String(decoding: $0, as: UTF8.self) }
        check(file == text, step, "the text is the file's, unchanged")
        let elements = editor.textView.mathElements
        let labelled = elements.allSatisfy { element in
            guard let label = element.accessibilityLabel(), !label.isEmpty else { return false }
            return text.contains(label)
        }
        check(!elements.isEmpty && labelled, step, "\(elements.count) formulas offered, each labelled with its TeX")
    }

    // MARK: - Diagrams

    /// The example note of diagrams by day, by night and in another theme, its blocks shown as written with their
    /// notices, a diagram with the caret in it, and a narrow page. Each step checks that the text is the file's,
    /// unchanged, and counts the diagrams drawn and the notices shown.
    private static var diagrams: [Step] {
        let looks: [(String, ThemeName, Appearance, String)] = [
            ("diagrams-day", .typewriter, .day, "## Flowcharts"),
            ("diagrams-night", .typewriter, .night, "## Flowcharts"),
            ("diagrams-book", .book, .day, "## Class"),
            ("diagrams-book-night", .book, .night, "## Gantt"),
            ("diagrams-sans-charts", .sans, .day, "## Pie"),
            ("diagrams-fallback", .typewriter, .day, "## Shown as written"),
        ]
        return looks.map { name, theme, appearance, from in
            note(name, "diagram-examples.md") { controller in
                await look(theme: theme, appearance: appearance)
                await showDiagrams(controller, from: from, caret: nil)
                checkDiagrams(controller, name, drawn: 12, notices: 3)
            }
        } + [
            note("diagrams-caret-inside", "diagram-examples.md") { controller in
                await look(theme: .typewriter, appearance: .day)
                await showDiagrams(controller, from: "## Flowcharts", caret: "Sow in trays")
                checkDiagrams(controller, "diagrams-caret-inside", drawn: 11, notices: 3)
                let frames = controller.editor.textView.editingFrames.count
                check(frames == 1, "diagrams-caret-inside", "1 frame drawn, found \(frames)")
            },
            note("diagrams-narrow", "diagram-examples.md") { controller in
                await look(theme: .typewriter, appearance: .day)
                await narrow(controller)
                await showDiagrams(controller, from: "## Flowcharts", caret: nil)
                checkDiagrams(controller, "diagrams-narrow", drawn: 12, notices: 3)
                let column = controller.editor.applier.columnWidth
                let widest = drawnDiagrams(controller.editor).map(\.size.width).max() ?? 0
                check(widest <= column + 0.5, "diagrams-narrow",
                      "every diagram fits the column (\(widest) of \(column))")
            },
        ]
    }

    /// Shows the note from `from` and waits until every diagram is laid out and styled.
    private static func showDiagrams(_ controller: NoteWindowController, from: String, caret: String?) async {
        await show(controller, from: from, caret: caret)
        await waitUntil(seconds: 10) { !controller.editor.diagrams.isBusy }
        await settle(controller.editor)
        try? await Task.sleep(for: .milliseconds(300))
        // The page as it is now, laid out from the top, so the photograph shows the place asked for.
        await show(controller, from: from, caret: caret)
    }

    /// The diagram decorations on the page that draw a diagram.
    private static func drawnDiagrams(_ editor: EditorViewController) -> [DiagramDecoration] {
        guard let storage = editor.textView.textStorage else { return [] }
        var found: [DiagramDecoration] = []
        storage.enumerateAttribute(.anclaBlock, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let decoration = value as? DiagramDecoration, decoration.diagram != nil { found.append(decoration) }
        }
        return found
    }

    /// Checks that the page shows the note's file as it is, with `drawn` diagrams drawn and `notices` blocks shown
    /// as written with the reason under them.
    private static func checkDiagrams(_ controller: NoteWindowController, _ step: String, drawn: Int, notices: Int) {
        let editor = controller.editor
        let text = editor.textView.string
        let file = controller.session.onDisk.map { String(decoding: $0, as: UTF8.self) }
        check(file == text, step, "the text is the file's, unchanged")
        let diagrams = drawnDiagrams(editor).count
        check(diagrams == drawn, step, "\(drawn) diagrams drawn, found \(diagrams)")
        guard let storage = editor.textView.textStorage else { return }
        var shown: [String] = []
        storage.enumerateAttribute(.anclaBlock, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if let notice = (value as? CodeBlockDecoration)?.notice { shown.append(notice.text) }
        }
        check(shown.count == notices, step, "\(notices) notices shown, found \(shown)")
    }

    // MARK: - Git

    private static let gitRemote = RemoteInfo(
        name: "origin", url: RemoteURL("https://example.invalid/lorem/notes.git"),
        pushURL: RemoteURL("https://example.invalid/lorem/notes.git"), remoteBranch: "main", hasUpstream: true)

    private static func gitStatus(
        changes: [GitChange] = [], conflicts: [String] = [], ahead: Int = 0, behind: Int = 0,
        state: RepositoryState = .clean
    ) -> GitStatus {
        GitStatus(
            branch: "main", isUnborn: false, upstream: "origin/main", changes: changes, conflicts: conflicts,
            ahead: ahead, behind: behind, state: state)
    }

    /// The indicator and its popover with made-up repository states, by day and by night. Nothing reads a
    /// repository or reaches a network: the folder's controller shows the state it is given.
    private static var git: [Step] {
        let synced = Date(timeIntervalSinceNow: -180)
        let setup = GitChange(path: "guides/setup.md", kind: .modified)
        let indicator: [(name: String, types: Bool, state: GitController.SnapshotState)] = [
            ("saved", false, .init(status: gitStatus(), remote: gitRemote, lastSynced: synced)),
            ("edited", true, .init(status: gitStatus(), remote: gitRemote)),
            ("ahead", false, .init(status: gitStatus(ahead: 2), remote: gitRemote)),
            ("behind", false, .init(status: gitStatus(behind: 1), remote: gitRemote)),
            ("ahead-behind", false, .init(status: gitStatus(ahead: 2, behind: 1), remote: gitRemote)),
            ("syncing", false, .init(status: gitStatus(changes: [setup]), remote: gitRemote, activity: .syncing)),
            ("not-synced", false, .init(status: gitStatus(ahead: 1), remote: gitRemote, problem: .offline)),
            ("identity-local", false, .init(
                status: gitStatus(changes: [GitChange(path: "readme.md", kind: .modified)]), problem: .identityMissing)),
            ("conflict", false, .init(
                status: gitStatus(conflicts: ["readme.md"], state: .merging), remote: gitRemote, problem: nil)),
        ]
        let changes = [
            GitChange(path: "readme.md", kind: .modified), GitChange(path: "garden.md", kind: .added),
            GitChange(path: "guides/old.md", kind: .deleted), GitChange(path: "guides/setup.md", kind: .renamed(from: "setup.md")),
        ] + (1...7).map { GitChange(path: "journal/2026/day-\($0).md", kind: .added) }
        let ssh = RemoteInfo(
            name: "origin", url: RemoteURL("git@github.com:lorem/notes.git"),
            pushURL: RemoteURL("git@github.com:lorem/notes.git"), remoteBranch: "main", hasUpstream: true)
        let gitHub = RemoteInfo(
            name: "origin", url: RemoteURL("https://github.com/lorem/notes.git"),
            pushURL: RemoteURL("https://github.com/lorem/notes.git"), remoteBranch: "main", hasUpstream: true)
        let popover: [(name: String, state: GitController.SnapshotState)] = [
            ("saved", .init(status: gitStatus(), remote: gitRemote, lastSynced: synced)),
            ("changes", .init(status: gitStatus(changes: changes, ahead: 1), remote: gitRemote, lastSynced: synced)),
            ("problem", .init(status: gitStatus(ahead: 1), remote: ssh, problem: .unsupportedRemote(ssh.url))),
            ("conflict", .init(status: gitStatus(conflicts: ["readme.md"], state: .merging), remote: gitRemote)),
            ("not-repository", .init(status: nil, canStartHistory: true)),
            ("no-remote", .init(status: gitStatus(), canConnectRemote: true)),
            ("identity-local", .init(
                status: gitStatus(changes: [GitChange(path: "readme.md", kind: .modified)]), problem: .identityMissing,
                canConnectRemote: true)),
            ("case-collision", .init(
                status: gitStatus(behind: 1), remote: gitRemote,
                problem: .needsManualUpdate(["Guides/setup.md", "guides/setup.md"], .caseCollision))),
            ("interrupted", .init(
                status: gitStatus(changes: [setup]), remote: gitRemote,
                problem: .interruptedUpdate(.rolledBack(unrestored: ["guides/setup.md"])))),
            ("sign-in", .init(status: gitStatus(ahead: 1), remote: gitHub, problem: .needsCredential(host: "github.com"))),
            ("sign-in-again", .init(status: gitStatus(ahead: 1), remote: gitHub, problem: .signInAgain(host: "github.com"))),
            ("token", .init(status: gitStatus(ahead: 1), remote: gitRemote, problem: .needsCredential(host: "example.invalid"))),
            ("offline", .init(status: gitStatus(ahead: 2), remote: gitRemote, problem: .offline, lastSynced: synced)),
            ("keychain-locked", .init(status: gitStatus(ahead: 1), remote: gitRemote, problem: .keychainLocked)),
            ("not-installed", .init(status: gitStatus(ahead: 1), remote: gitHub, problem: .notInstalled(host: "github.com"))),
            ("identity", .init(
                status: gitStatus(changes: [GitChange(path: "readme.md", kind: .modified)]), remote: gitRemote,
                problem: .identityMissing)),
            ("markers", .init(
                status: gitStatus(changes: [GitChange(path: "readme.md", kind: .modified)]), remote: gitRemote,
                problem: .conflictMarkers(["readme.md"]))),
            ("blocked", .init(
                status: gitStatus(changes: [GitChange(path: "readme.md", kind: .modified)], behind: 2), remote: gitRemote,
                problem: .blockedByLocalChanges(["readme.md"]))),
            ("other", .init(
                status: gitStatus(ahead: 1), remote: gitRemote,
                problem: .other("unexpected reply from the remote: object 4b825dc6 is missing from the pack"))),
        ]
        let appearances: [Appearance] = [.day, .night]
        return appearances.flatMap { appearance in
            indicator.map { item in
                note("git-indicator-\(item.name)-\(appearance.rawValue)") { controller in
                    if appearance == .night { await look(appearance: appearance) }
                    if item.types {
                        type("Typed.", in: controller)
                        await settle(controller.editor)
                    }
                    await showGit(item.state)
                    print("snapshot: git-indicator-\(item.name): \(controller.editor.indicator.state)")
                }
            }
        } + appearances.flatMap { appearance in
            popover.map { item in
                note("git-popover-\(item.name)-\(appearance.rawValue)", window: { $0.syncPopover.window }, cleanup: { controller in
                    controller.syncPopover.close()
                }) { controller in
                    if appearance == .night { await look(appearance: appearance) }
                    if item.state.remote == gitHub { workspace?.signInFlow = SnapshotGitHub.flow(.waits) }
                    await showGit(item.state)
                    controller.showSyncPopover()
                    try? await Task.sleep(for: .milliseconds(300))
                    let shown = controller.syncPopover.isShown ? "shown" : "not shown"
                    print("snapshot: git-popover-\(item.name): \(shown), \(controller.syncPopover.model.summary.headline), actions \(controller.syncPopover.model.summary.actions)")
                }
            }
        } + [gitPopoverToggle, gitSyncMenu] + gitConflict + gitUnusedImages
    }

    /// Writes invented images into the fixture folder, at repository-relative paths.
    private static func writeImages(_ paths: [String]) {
        guard let root = workspace?.root, let png = try? SnapshotFixtures.shapesPNG() else { return }
        for path in paths {
            let url = root.appendingPathComponent(path)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? png.write(to: url)
        }
    }

    /// Tells the folder a save committed `notes` and waits for the images it offers.
    private static func committed(_ notes: [String]) async {
        guard let git = workspace?.git else { return }
        git.onCommitted?(notes)
        await waitUntil { !git.unusedImages.isEmpty }
    }

    /// The popover after a save left images no note links to, by day and by night; and what Delete and Keep do,
    /// with images linked from another note and from text not saved yet.
    private static var gitUnusedImages: [Step] {
        let synced = Date(timeIntervalSinceNow: -60)
        let images = [
            "compost/heap-in-march.png", "compost/sieve.jpg", "compost/worms.png",
            "compost/the-heap-turned-over-after-three-weeks-of-autumn-rain-on-the-north-bed.png", "compost/zinnias.png",
        ]
        let appearances: [Appearance] = [.day, .night]
        return appearances.map { appearance in
            note("git-popover-unused-images-\(appearance.rawValue)", window: { $0.syncPopover.window }, cleanup: { controller in
                controller.syncPopover.close()
            }) { controller in
                if appearance == .night { await look(appearance: appearance) }
                writeImages(images)
                await showGit(.init(status: gitStatus(), remote: gitRemote, lastSynced: synced))
                await committed(["compost.md"])
                controller.showSyncPopover()
                await waitUntil { workspace?.git?.imageCheck == .idle }
                try? await Task.sleep(for: .milliseconds(300))
                let offered = controller.syncPopover.model.unusedImages
                check(offered == images.sorted(), "git-popover-unused-images", "every unlinked image offered: \(offered)")
            }
        } + [
            note("git-unused-images-delete", snaps: false) { controller in
                guard let workspace, let root = workspace.root else { return }
                writeImages(["compost/gone.png", "compost/linked.png", "compost/typed.png"])
                // Written on disk just before the save, before the index hears of it.
                try? Data("# Links\n\n![heap](compost/linked.png)\n".utf8).write(to: root.appendingPathComponent("links.md"))
                type("\n![typed](compost/typed.png)\n", in: controller)
                await showGit(.init(status: gitStatus(), remote: gitRemote))
                await committed(["compost.md"])
                let offered = workspace.git?.unusedImages ?? []
                check(offered == ["compost/gone.png"], "git-unused-images-delete", "only the unlinked image: \(offered)")
                controller.syncPopover.model.settleUnusedImages(true)
                await waitUntil { workspace.git?.imageCheck == .idle && workspace.git?.unusedImages.isEmpty == true }
                let gone = !FileManager.default.fileExists(atPath: root.appendingPathComponent("compost/gone.png").path)
                let left = FileManager.default.fileExists(atPath: root.appendingPathComponent("compost/linked.png").path)
                check(gone && left, "git-unused-images-delete", "the unlinked image deleted, the linked ones left")
                check(workspace.git?.unusedImages.isEmpty == true, "git-unused-images-delete", "nothing offered after Delete")
            },
            note("git-unused-images-keep", snaps: false) { controller in
                guard let workspace, let root = workspace.root else { return }
                writeImages(["compost/spare.png"])
                await showGit(.init(status: gitStatus(), remote: gitRemote))
                await committed(["compost.md"])
                let offered = workspace.git?.unusedImages ?? []
                controller.syncPopover.model.settleUnusedImages(false)
                workspace.git?.onCommitted?(["compost.md"])
                try? await Task.sleep(for: .milliseconds(500))
                let after = workspace.git?.unusedImages ?? []
                let kept = FileManager.default.fileExists(atPath: root.appendingPathComponent("compost/spare.png").path)
                check(offered == ["compost/spare.png"] && after.isEmpty && kept, "git-unused-images-keep",
                      "a kept image stays and is not offered again: \(offered) then \(after)")
                let stored = workspace.preferences.keptImages(in: root.standardizedFileURL.path)
                check(stored == ["compost/spare.png"], "git-unused-images-keep", "the kept image is remembered: \(stored)")
                try? FileManager.default.removeItem(at: root.appendingPathComponent("compost/spare.png"))
                writeImages(["compost/spare2.png"])
                workspace.git?.offerUnusedImages(["compost/spare2.png"])
                workspace.keepUnusedImages()
                workspace.open(folder: root)
                await waitUntil { workspace.git?.isBusy == false }
                let restored = workspace.git?.keptImages ?? []
                let pruned = workspace.preferences.keptImages(in: root.standardizedFileURL.path)
                check(restored == ["compost/spare2.png"] && pruned == ["compost/spare2.png"], "git-unused-images-keep",
                      "kept images come back after reopening, gone ones forgotten: \(restored), \(pruned)")
            },
            note("git-unused-images-relinked", snaps: false) { controller in
                guard let workspace else { return }
                writeImages(["compost/again.png"])
                await showGit(.init(status: gitStatus(), remote: gitRemote))
                await committed(["compost.md"])
                let before = workspace.git?.unusedImages ?? []
                type("\n![again](compost/again.png)\n", in: controller)
                controller.showSyncPopover()
                let hidden = controller.syncPopover.model.imageCheck == .checking
                await waitUntil { workspace.git?.imageCheck == .idle }
                let offered = controller.syncPopover.model.unusedImages
                controller.syncPopover.close()
                check(before == ["compost/again.png"] && hidden && offered.isEmpty, "git-unused-images-relinked",
                      "an image linked again is not offered: \(before), hidden while checking \(hidden), then \(offered)")
            },
        ]
    }

    /// Reports whether File ▸ Sync Now is enabled in states where it must be and must not be.
    private static var gitSyncMenu: Step {
        note("git-menu-sync", snaps: false) { _ in
            let ssh = RemoteInfo(
                name: "origin", url: RemoteURL("git@github.com:lorem/notes.git"),
                pushURL: RemoteURL("git@github.com:lorem/notes.git"), remoteBranch: "main", hasUpstream: true)
            let states: [(name: String, expected: Bool, state: GitController.SnapshotState)] = [
                ("remote", true, .init(status: gitStatus(ahead: 1), remote: gitRemote)),
                ("no remote", false, .init(status: gitStatus())),
                ("not a repository", false, .init(status: nil)),
                ("ssh remote", false, .init(status: gitStatus(), remote: ssh)),
                ("merging", false, .init(status: gitStatus(conflicts: ["readme.md"], state: .merging), remote: gitRemote)),
                ("syncing", false, .init(status: gitStatus(), remote: gitRemote, activity: .syncing)),
            ]
            let item = NSApp.mainMenu?.items.lazy.compactMap(\.submenu).flatMap(\.items)
                .first { $0.action == #selector(AppDelegate.syncNow(_:)) }
            guard let item, let appDelegate else {
                print("snapshot: git-menu-sync: no Sync Now item")
                return
            }
            let key = "\(item.keyEquivalentModifierMask == [.command, .control] ? "⌃⌘" : "?")\(item.keyEquivalent.uppercased())"
            for entry in states {
                await showGit(entry.state)
                let enabled = appDelegate.validateMenuItem(item)
                let verdict = enabled == entry.expected ? "ok" : "WRONG"
                print("snapshot: git-menu-sync: \(item.title) \(key), \(entry.name): \(enabled ? "enabled" : "disabled") (\(verdict))")
            }
        }
    }

    /// A note in conflict, with its notice before and after a save that left markers in, and the popover listing
    /// a conflicted note and a conflicted picture, by day and by night.
    private static var gitConflict: [Step] {
        let merging = gitStatus(conflicts: ["images/photo.png", "readme.md"], state: .merging)
        let notes: [(name: String, state: GitController.SnapshotState)] = [
            ("note", .init(status: merging, remote: gitRemote, canUndoMerge: true)),
            ("note-marked", .init(status: merging, remote: gitRemote, stillMarked: ["readme.md"])),
        ]
        let appearances: [Appearance] = [.day, .night]
        return appearances.flatMap { appearance in
            notes.map { item in
                note("git-conflict-\(item.name)-\(appearance.rawValue)") { controller in
                    if appearance == .night { await look(appearance: appearance) }
                    await showGit(item.state)
                    let bar = controller.editor.noticeBar
                    print("snapshot: git-conflict-\(item.name): notice \(bar.isHidden ? "hidden" : "shown"), buttons \(bar.actionTitles), indicator \(controller.editor.indicator.state)")
                }
            }
        } + [
            note("git-conflict-note-narrow") { controller in
                guard let window = controller.window else { return }
                window.setContentSize(NSSize(width: 200, height: 200))
                window.setContentSize(window.contentMinSize)
                await showGit(notes[0].state)
                await settle(controller.editor)
                let bar = controller.editor.noticeBar
                print("snapshot: git-conflict-note-narrow: in \(window.contentLayoutRect.size), sentence \(bar.showsMessage ? "shown" : "hidden"), tooltip and label kept: \(bar.accessibilityLabel() ?? "none")")
            },
        ] + appearances.map { appearance in
            note("git-conflict-popover-\(appearance.rawValue)", window: { $0.syncPopover.window }, cleanup: { controller in
                controller.syncPopover.close()
            }) { controller in
                if appearance == .night { await look(appearance: appearance) }
                await showGit(.init(status: merging, remote: gitRemote, canUndoMerge: true))
                controller.showSyncPopover()
                try? await Task.sleep(for: .milliseconds(300))
                let summary = controller.syncPopover.model.summary
                print("snapshot: git-conflict-popover: \(summary.headline), lines \(summary.lines), actions \(summary.actions)")
            }
        }
    }

    /// Clicks the indicator twice through the event queue, as the user would, and reports whether the popover is
    /// shown after each click: a click while it is open closes it, the next one opens it again.
    private static var gitPopoverToggle: Step {
        note("git-popover-toggle", snaps: false) { controller in
            await showGit(.init(status: gitStatus(), remote: gitRemote))
            let popover = controller.syncPopover
            makeKey(controller)
            controller.showSyncPopover()
            await waitUntil { popover.isShown }
            let opened = popover.isShown
            makeKey(controller)
            clickIndicator(controller)
            await waitUntil { !popover.isShown }
            let afterFirst = popover.isShown
            makeKey(controller)
            clickIndicator(controller)
            await waitUntil { popover.isShown }
            let afterSecond = popover.isShown
            controller.syncPopover.close()
            print("snapshot: git-popover-toggle: opened \(opened), shown after a click \(afterFirst), after another \(afterSecond)")
        }
    }

    /// Makes the note window key, as before a click by the user. The app is not brought forward, so the
    /// keyboard stays with whatever the person at the Mac is using.
    private static func makeKey(_ controller: NoteWindowController) {
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// Posts a mouse down and up at the middle of the note window's indicator.
    private static func clickIndicator(_ controller: NoteWindowController) {
        guard let window = controller.window else { return }
        let indicator = controller.editor.indicator
        let point = indicator.convert(NSPoint(x: indicator.bounds.midX, y: indicator.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// Gives the folder's controller `state` once it has opened, and lets the windows show it.
    private static func showGit(_ state: GitController.SnapshotState) async {
        guard let workspace else { return }
        await waitUntil { workspace.git?.isBusy == false }
        workspace.git?.snapshotState(state)
        try? await Task.sleep(for: .milliseconds(100))
    }

    // MARK: - Accounts

    /// The account sheets and the Settings account section, by day and by night, with a GitHub of the run's own and
    /// credentials kept in memory.
    private static var gitAccount: [Step] {
        let gitHub = RemoteInfo(
            name: "origin", url: RemoteURL("https://github.com/lorem/notes.git"),
            pushURL: RemoteURL("https://github.com/lorem/notes.git"), remoteBranch: "main", hasUpstream: true)
        let repositoryIdentity = GitIdentity(name: "Test Writer", email: "writer@example.invalid")
        let sheets: [(name: String, state: GitController.SnapshotState, flow: SnapshotGitHub.Outcome?, kind: AccountSheet.Kind)] = [
            ("sign-in-code", .init(status: gitStatus(ahead: 1), remote: gitHub, problem: .needsCredential(host: "github.com")),
             .waits, .signIn(host: "github.com")),
            ("sign-in-expired", .init(status: gitStatus(ahead: 1), remote: gitHub, problem: .needsCredential(host: "github.com")),
             .expires, .signIn(host: "github.com")),
            ("token-sheet", .init(status: gitStatus(ahead: 1), remote: gitRemote, problem: .needsCredential(host: "example.invalid")),
             nil, .token(host: "example.invalid")),
            ("identity-sheet", .init(status: gitStatus(changes: [GitChange(path: "readme.md", kind: .modified)]), remote: gitRemote,
                                     problem: .identityMissing),
             nil, .identity),
            ("start-history-sheet", .init(status: nil, canStartHistory: true), nil, .startHistory),
            ("connect-remote-sheet", .init(status: gitStatus(), canConnectRemote: true), nil, .connectRemote),
            ("connect-remote-ssh", .init(status: gitStatus(), canConnectRemote: true), nil, .connectRemote),
        ]
        let settings: [(name: String, state: GitController.SnapshotState, signIn: Bool, identity: Bool)] = [
            ("settings-github", .init(status: gitStatus(), remote: gitHub, account: .gitHub(login: "writer")), false, true),
            ("settings-token", .init(status: gitStatus(), remote: gitRemote, repositoryIdentity: repositoryIdentity, account: .token),
             false, false),
            ("settings-none", .init(status: gitStatus(), remote: gitHub, account: .none), true, false),
            ("settings-unreadable", .init(status: gitStatus(), remote: gitHub, account: .unreadable(.keychainDenied)),
             false, false),
            ("settings-local", .init(status: gitStatus()), false, false),
        ]
        let appearances: [Appearance] = [.day, .night]
        return appearances.flatMap { appearance in
            sheets.map { item in
                note("git-\(item.name)-\(appearance.rawValue)", window: { _ in workspace?.sheet?.window }) { controller in
                    if appearance == .night { await look(appearance: appearance) }
                    await showGit(item.state)
                    if let outcome = item.flow {
                        workspace?.signInFlow = SnapshotGitHub.flow(outcome, interval: outcome == .waits ? .seconds(5) : .milliseconds(50))
                    }
                    workspace?.present(item.kind, on: controller.window)
                    if case .token = item.kind {
                        workspace?.sheet?.token?.token = "test-token-1"
                    }
                    if case .connectRemote = item.kind {
                        workspace?.sheet?.connectRemote?.address = item.name == "connect-remote-ssh"
                            ? "git@github.com:lorem/notes.git" : "https://example.invalid/lorem/notes.git"
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                    let sheet = workspace?.sheet
                    let phase: String = sheet?.signIn.map { String(describing: $0.phase) } ?? "-"
                    let shown: String = sheet?.window?.isVisible == true ? "shown" : "not shown"
                    let focus: String = (sheet?.window?.firstResponder as? NSTextView).flatMap { ($0.delegate as? NSTextField)?.placeholderString } ?? "none"
                    print("snapshot: git-\(item.name): sheet \(shown), sign-in \(phase), focus \(focus)")
                }
            }
        } + appearances.flatMap { appearance in
            settings.map { item in
                note("git-\(item.name)-\(appearance.rawValue)", window: { _ in appDelegate?.settings?.window }) { _ in
                    if appearance == .night { await look(appearance: appearance) }
                    if item.signIn { workspace?.signInFlow = SnapshotGitHub.flow(.waits) }
                    if item.identity {
                        workspace?.preferences.commitName = "Test Writer"
                        workspace?.preferences.commitEmail = "writer@example.invalid"
                    }
                    await showGit(item.state)
                    await showSettings(.git, step: "git-\(item.name)-\(appearance.rawValue)")
                    let account: String = workspace?.git.map { String(describing: $0.account) } ?? "no repository"
                    print("snapshot: git-\(item.name): account \(account)")
                }
            }
        }
    }

    // MARK: - Pulling

    /// With `ANCLA_SNAPSHOT_GIT=<clone>` and `ANCLA_SNAPSHOT_GIT_OTHER=<clone>`, two clones of one remote: steps open
    /// the first, as the user's folder, and commit and push from the second, as another device would. Both are
    /// changed for real.
    private static var gitClones: (work: URL, other: URL)? {
        let environment = ProcessInfo.processInfo.environment
        guard let work = environment["ANCLA_SNAPSHOT_GIT"], !work.isEmpty,
              let other = environment["ANCLA_SNAPSHOT_GIT_OTHER"], !other.isEmpty
        else { return nil }
        return (URL(fileURLWithPath: work, isDirectory: true), URL(fileURLWithPath: other, isDirectory: true))
    }

    private nonisolated static let pullNote = "alpha.md"

    /// Remote changes reaching the open note: when the folder opens, when the app comes back after a while away,
    /// held back while the note has unwritten edits and merged in by the save, and a pull blocked by a change on
    /// disk that the save brings in.
    private static var gitPull: [Step] { [
        gitPullStep("git-pull-open") { _ in
            let heading = await pushFromOtherClone(firstLine: "# Alpha, from the other device \(stamp())")
            await openWorkClone()
            guard let controller = workspace?.windows[pullNote] else { return print("snapshot: git-pull-open: no note") }
            await waitForPull(controller, showing: heading)
            report("git-pull-open", controller, expecting: heading)
        },
        gitPullStep("git-pull-activation") { _ in
            await openWorkClone()
            guard let controller = workspace?.windows[pullNote], let git = workspace?.git else { return }
            await waitUntil(seconds: 10) { git.pullSchedule.lastPull != nil && !git.isBusy }
            let heading = await pushFromOtherClone(firstLine: "# Alpha, revised elsewhere \(stamp())")
            // As if the app had been in the background for two minutes.
            git.pullSchedule.resignedActive(at: Date(timeIntervalSinceNow: -120))
            workspace?.appBecameActive()
            await waitForPull(controller, showing: heading)
            report("git-pull-activation", controller, expecting: heading)
        },
        gitPullStep("git-pull-edited") { _ in
            await openWorkClone()
            guard let controller = workspace?.windows[pullNote], let git = workspace?.git else { return }
            await waitUntil(seconds: 10) { git.pullSchedule.lastPull != nil && !git.isBusy }
            caretAtEnd(controller.editor)
            type("\nTyped while the remote moved \(stamp()).", in: controller)
            await settle(controller.editor)
            let heading = await pushFromOtherClone(firstLine: "# Alpha, edited elsewhere \(stamp())")
            git.pullSchedule.resignedActive(at: Date(timeIntervalSinceNow: -120))
            workspace?.appBecameActive()
            try? await Task.sleep(for: .seconds(1))
            let text = controller.editor.textView.string
            print("snapshot: git-pull-edited: before saving, busy \(git.isBusy), deferred \(git.pullSchedule.pullDeferred), note reloaded \(text.hasPrefix(heading)), typed kept \(text.contains("Typed while the remote moved")), notice \(controller.session.diskNotice.map { "\($0)" } ?? "none")")
            controller.save()
            await waitForPull(controller, showing: heading)
            report("git-pull-edited", controller, expecting: heading)
            let typed = controller.editor.textView.string.contains("Typed while the remote moved")
            print("snapshot: git-pull-edited: after saving, typed text kept \(typed), edited \(controller.session.isEdited)")
        },
        gitPullStep("git-pull-blocked", window: { $0?.syncPopover.window }) { _ in
            await openWorkClone()
            guard let controller = workspace?.windows[pullNote], let git = workspace?.git,
                  let work = gitClones?.work else { return }
            await waitUntil(seconds: 10) { git.pullSchedule.lastPull != nil && !git.isBusy }
            // A change on disk to the note the remote changes too, made outside the editor.
            let url = work.appendingPathComponent(pullNote)
            let disk = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try? (disk + "\nWritten on disk \(stamp()).").write(to: url, atomically: true, encoding: .utf8)
            await waitUntil { controller.editor.textView.string.contains("Written on disk") }
            let heading = await pushFromOtherClone(firstLine: "# Alpha, changed while blocked \(stamp())")
            git.pullSchedule.resignedActive(at: Date(timeIntervalSinceNow: -120))
            workspace?.appBecameActive()
            await waitUntil(seconds: 10) { !git.isBusy && git.problem != nil }
            print("snapshot: git-pull-blocked: problem \(git.problem.map { "\($0)" } ?? "none"), indicator \(controller.editor.indicator.state), note reloaded \(controller.editor.textView.string.hasPrefix(heading))")
            controller.showSyncPopover()
            try? await Task.sleep(for: .milliseconds(300))
            print("snapshot: git-pull-blocked: popover \(controller.syncPopover.model.summary.headline), actions \(controller.syncPopover.model.summary.actions)")
        } cleanup: { _ in
            guard let controller = workspace?.windows[pullNote] else { return }
            controller.syncPopover.close()
            controller.save()
            await waitForPull(controller, showing: "# Alpha, changed while blocked")
            report("git-pull-blocked, saved", controller, expecting: "# Alpha, changed while blocked")
        },
    ] + gitConflictClones }

    /// A conflict made for real between the two clones: kept from the other side (and Undo bringing the markers
    /// back), resolved by editing the markers away, and undone.
    private static var gitConflictClones: [Step] { [
        gitPullStep("git-conflict-keep") { _ in
            guard let (controller, git, _, theirs) = await makeConflict("git-conflict-keep") else { return }
            controller.editor.onKeepSide?(.theirs)
            await waitUntil(seconds: 15) { !git.isBusy && !git.isMerging && controller.editor.textView.string.hasPrefix(theirs) }
            conflictReport("git-conflict-keep, kept theirs", controller)
            controller.editor.textView.undoManager?.undo()
            await settle(controller.editor)
            let marked = controller.editor.textView.string.contains("<<<<<<< mine")
            print("snapshot: git-conflict-keep: after Undo, markers back \(marked), edited \(controller.session.isEdited)")
            // Saving the marked text commits nothing.
            controller.save()
            await waitUntil(seconds: 10) { !git.isBusy && git.problem != nil }
            conflictReport("git-conflict-keep, saved after Undo", controller)
            controller.editor.textView.undoManager?.redo()
            await settle(controller.editor)
            controller.save()
            await waitUntil(seconds: 10) { !git.isBusy && git.problem == nil }
            print("snapshot: git-conflict-keep: after Redo and saving, shows theirs \(controller.editor.textView.string.hasPrefix(theirs)), edited \(controller.session.isEdited)")
            conflictReport("git-conflict-keep, saved after Redo", controller)
        },
        gitPullStep("git-conflict-edit") { _ in
            guard let (controller, git, mine, theirs) = await makeConflict("git-conflict-edit") else { return }
            // Saved with the markers still in: the conflict stays.
            controller.save()
            await waitUntil(seconds: 10) { !git.isBusy && controller.session.conflict == .stillMarked }
            conflictReport("git-conflict-edit, saved with markers", controller)
            let text = controller.editor.textView.string
            guard let start = text.range(of: "<<<<<<< mine\n"), let end = text.range(of: ">>>>>>> origin\n") else {
                return print("snapshot: git-conflict-edit: no markers")
            }
            let settled = "# Alpha, both: \(mine.dropFirst(2)) and \(theirs.dropFirst(2))\n"
            let textView = controller.editor.textView
            let range = NSRange(start.lowerBound..<end.upperBound, in: text)
            textView.setSelectedRange(range)
            textView.insertText(settled, replacementRange: range)
            await settle(controller.editor)
            controller.save()
            await waitUntil(seconds: 15) { !git.isBusy && !git.isMerging }
            conflictReport("git-conflict-edit, saved without markers", controller)
        },
        gitPullStep("git-conflict-undo") { _ in
            guard let (controller, git, mine, _) = await makeConflict("git-conflict-undo") else { return }
            let canUndo = git.canUndoMerge
            let undone = await git.undoMerge()
            await waitUntil(seconds: 10) { controller.editor.textView.string.hasPrefix(mine) }
            print("snapshot: git-conflict-undo: could undo \(canUndo), undone \(undone), shows mine \(controller.editor.textView.string.hasPrefix(mine)), ahead \(git.status?.ahead ?? -1), behind \(git.status?.behind ?? -1), merging \(git.isMerging)")
        } cleanup: { _ in
            // Saving merges again; keeping mine concludes it, so the clones end in step.
            guard let controller = workspace?.windows[pullNote], let git = workspace?.git else { return }
            controller.save()
            await waitUntil(seconds: 15) { !git.isBusy && git.isMerging }
            controller.editor.onKeepSide?(.mine)
            await waitUntil(seconds: 15) { !git.isBusy && !git.isMerging }
            conflictReport("git-conflict-undo, kept mine", controller)
        },
    ] }

    /// Opens the user's clone, pushes a new first line of `pullNote` from the other clone, types another first line
    /// in the note and saves: the save merges and stops at the conflict.
    private static func makeConflict(
        _ name: String
    ) async -> (NoteWindowController, GitController, mine: String, theirs: String)? {
        await openWorkClone()
        guard let controller = workspace?.windows[pullNote], let git = workspace?.git else {
            print("snapshot: \(name): no note")
            return nil
        }
        await waitUntil(seconds: 10) { git.pullSchedule.lastPull != nil && !git.isBusy }
        let theirs = await pushFromOtherClone(firstLine: "# Alpha, theirs \(stamp())")
        let mine = "# Alpha, mine \(stamp())"
        let textView = controller.editor.textView
        let firstLine = (textView.string as NSString).lineRange(for: NSRange(location: 0, length: 0))
        textView.setSelectedRange(firstLine)
        textView.insertText(mine + "\n", replacementRange: firstLine)
        await settle(controller.editor)
        controller.save()
        await waitUntil(seconds: 15) {
            !git.isBusy && git.isMerging && controller.editor.textView.string.contains("<<<<<<< mine")
        }
        await settle(controller.editor)
        conflictReport("\(name), conflict", controller)
        return (controller, git, mine, theirs)
    }

    private static func conflictReport(_ name: String, _ controller: NoteWindowController) {
        let git = workspace?.git
        let markers = controller.editor.textView.string.contains("<<<<<<< mine")
        let notice = controller.session.conflict.map { "\($0)" } ?? "none"
        let status = git?.status.map { "state \($0.state), conflicts \($0.conflicts), ahead \($0.ahead), behind \($0.behind)" } ?? "none"
        print("snapshot: \(name): markers \(markers), conflict notice \(notice), bar \(controller.editor.noticeBar.isHidden ? "hidden" : "shown"), edited \(controller.session.isEdited), indicator \(controller.editor.indicator.state.dot), can undo \(git?.canUndoMerge ?? false), \(status), problem \(git?.problem.map { "\($0)" } ?? "none")")
    }

    private static func gitPullStep(
        _ name: String, window: (@MainActor (NoteWindowController?) -> NSWindow?)? = nil,
        _ setup: @escaping @MainActor (NoteWindowController?) async -> Void,
        cleanup: @escaping @MainActor (NoteWindowController?) async -> Void = { _ in }
    ) -> Step {
        Step(
            name: name, folder: .none,
            window: { _ in window?(workspace?.windows[pullNote]) ?? workspace?.windows[pullNote]?.window },
            setup: setup, cleanup: cleanup)
    }

    /// A word that changes every run, so each step's remote change differs from the last.
    private static func stamp() -> String {
        String(Int(Date().timeIntervalSince1970) % 100_000)
    }

    /// Opens the user's clone and its note `pullNote`.
    private static func openWorkClone() async {
        guard let workspace, let work = gitClones?.work else { return }
        workspace.open(folder: work)
        for _ in 0..<100 where workspace.index == nil || workspace.isIndexing {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if workspace.windows[pullNote] == nil {
            for controller in Array(workspace.windows.values) { controller.window?.close() }
            workspace.openNote(path: pullNote)
        }
        if let controller = workspace.windows[pullNote] {
            if let window = controller.window { place(window) }
            await settle(controller.editor)
        }
    }

    /// In the other clone: brings in the remote's changes, replaces the first line of `pullNote`, commits and pushes.
    /// Returns the line.
    private static func pushFromOtherClone(firstLine: String) async -> String {
        guard let other = gitClones?.other else { return firstLine }
        let done = await Task.detached { () -> String in
            do {
                guard let repository = try GitRepository.open(other) else { return "not a repository" }
                let identity = GitIdentity(name: "Test Writer", email: "writer@example.invalid")
                let context: @Sendable () throws -> TransportContext = { TransportContext(client: URLSessionSmartHTTPClient()) }
                _ = try SyncEngine.run(SyncRequest(commitMessage: nil, identity: identity, push: false), in: repository, context: context)
                let url = other.appendingPathComponent(pullNote)
                var lines = (try String(contentsOf: url, encoding: .utf8)).components(separatedBy: "\n")
                lines[0] = firstLine
                try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
                let report = try SyncEngine.run(
                    SyncRequest(commitMessage: "Update \(pullNote)", identity: identity, push: true), in: repository, context: context)
                return report.pushed ? "pushed" : "not pushed: \(String(describing: report.integrate))"
            } catch {
                return "failed: \(error)"
            }
        }.value
        print("snapshot: other clone: \(done)")
        return firstLine
    }

    /// Waits for the folder's operation to end and the note to start with `heading`.
    private static func waitForPull(_ controller: NoteWindowController, showing heading: String) async {
        try? await Task.sleep(for: .milliseconds(200))
        await waitUntil(seconds: 10) {
            workspace?.git?.isBusy == false && controller.editor.textView.string.hasPrefix(heading)
        }
        await settle(controller.editor)
    }

    private static func report(_ name: String, _ controller: NoteWindowController, expecting heading: String) {
        let git = workspace?.git
        let shows = controller.editor.textView.string.hasPrefix(heading)
        let notice = controller.session.diskNotice.map { "\($0)" } ?? "none"
        print("snapshot: \(name): note shows the remote change \(shows), edited \(controller.session.isEdited), notice \(notice), indicator \(controller.editor.indicator.state), problem \(git?.problem.map { "\($0)" } ?? "none"), last pull \(git?.pullSchedule.lastPull != nil)")
    }

    // MARK: - Saving on its own

    /// Automatic saving in the user's clone: the note written as typing stops, committed after the pause (shortened
    /// to five seconds), when the window closes, refused by conflict markers the app wrote, stopped at a conflict on a file that is not a note and
    /// resolved from the popover, and at quit (`git-manual-quit`: with automatic saving off, the note is only
    /// written). `git-relaunch` opens the clone as a launch after `git-quit` would, then syncs.
    private static var gitAutoSave: [Step] { [
        gitPullStep("git-autosave-quiet") { _ in
            guard let (controller, git) = await openForAutoSave("git-autosave-quiet") else { return }
            let started = Date()
            type("\nTyped, saved on its own \(stamp()).", in: controller)
            try? await Task.sleep(for: .seconds(1))
            type(" More.", in: controller)
            try? await Task.sleep(for: .milliseconds(1500))
            let early = !controller.session.isEdited
            await waitUntil(seconds: 5) { !controller.session.isEdited }
            let written = Date().timeIntervalSince(started)
            try? await Task.sleep(for: .milliseconds(300))
            let uncommitted = git.status?.changes.count ?? -1
            let notice = controller.session.diskNotice.map { "\($0)" } ?? "none"
            autoSaveReport("git-autosave-quiet, written", controller)
            await waitUntil(seconds: 15) { !git.isBusy && git.status?.ahead == 0 && git.status?.changes.isEmpty == true }
            let waited = Date().timeIntervalSince(started)
            print("snapshot: git-autosave-quiet: written before typing stopped \(early), written after \(String(format: "%.1f", written)) s with \(uncommitted) uncommitted, disk notice \(notice), committed after \(String(format: "%.1f", waited)) s")
            autoSaveReport("git-autosave-quiet", controller)
        },
        gitPullStep("git-autosave-close") { _ in
            guard let (controller, git) = await openForAutoSave("git-autosave-close") else { return }
            git.autoSave.idlePeriod = .seconds(300)
            type("\nTyped, saved on closing \(stamp()).", in: controller)
            // Written to the file as typing stops; closing still commits it.
            await waitUntil(seconds: 5) { !controller.session.isEdited }
            print("snapshot: git-autosave-close: written before closing \(!controller.session.isEdited), changes \(git.status?.changes.count ?? -1)")
            controller.window?.performClose(nil)
            let closed = workspace?.windows[pullNote] == nil
            await waitUntil(seconds: 10) { !git.isBusy && git.status?.ahead == 0 && git.status?.changes.isEmpty == true }
            print("snapshot: git-autosave-close: window closed \(closed), busy \(git.isBusy), ahead \(git.status?.ahead ?? -1), changes \(git.status?.changes.count ?? -1), problem \(git.problem.map { "\($0)" } ?? "none"), terminations held \(TerminationHold.count)")
            await openWorkClone()
        },
        gitPullStep("git-autosave-markers") { _ in
            guard let (controller, git) = await openForAutoSave("git-autosave-markers") else { return }
            caretAtEnd(controller.editor)
            type("\n<<<<<<< mine\nOne side.\n=======\nOther side.\n>>>>>>> origin\n", in: controller)
            await waitUntil(seconds: 10) { !controller.session.isEdited && !git.isBusy && !git.markedNotes.isEmpty }
            try? await Task.sleep(for: .milliseconds(300))
            print("snapshot: git-autosave-markers: marked \(git.markedNotes.sorted()), problem \(git.problem.map { "\($0)" } ?? "none"), uncommitted \(git.status?.changes.map(\.path) ?? []), notice \(controller.session.conflict.map { "\($0)" } ?? "none")")
        } cleanup: { _ in
            guard let controller = workspace?.windows[pullNote], let git = workspace?.git else { return }
            let textView = controller.editor.textView
            let text = textView.string
            if let start = text.range(of: "\n<<<<<<< mine\n"), let end = text.range(of: ">>>>>>> origin\n") {
                let range = NSRange(start.lowerBound..<end.upperBound, in: text)
                textView.setSelectedRange(range)
                textView.insertText("", replacementRange: range)
            }
            await waitUntil(seconds: 10) { !controller.session.isEdited && !git.isBusy && git.markedNotes.isEmpty && git.status?.changes.isEmpty == true }
            autoSaveReport("git-autosave-markers, markers removed", controller)
        },
        gitPullStep("git-autosave-binary", window: { $0?.syncPopover.window }) { _ in
            guard let (controller, git) = await openForAutoSave("git-autosave-binary") else { return }
            let file = "picture-\(stamp()).bin"
            _ = await pushFromOtherClone(file: file, bytes: binary("base"))
            git.pullSchedule.resignedActive(at: Date(timeIntervalSinceNow: -120))
            workspace?.appBecameActive()
            guard let work = gitClones?.work else { return }
            let url = work.appendingPathComponent(file)
            await waitUntil(seconds: 10) { !git.isBusy && FileManager.default.fileExists(atPath: url.path) }
            try? binary("mine").write(to: url)
            _ = await pushFromOtherClone(file: file, bytes: binary("theirs"))
            caretAtEnd(controller.editor)
            type("\nTyped beside a picture \(stamp()).", in: controller)
            await waitUntil(seconds: 15) { !git.isBusy && git.isMerging }
            print("snapshot: git-autosave-binary: merging \(git.isMerging), conflicts \(git.status?.conflicts ?? []), file holds mine \((try? Data(contentsOf: url)) == binary("mine"))")
            controller.showSyncPopover()
            try? await Task.sleep(for: .milliseconds(400))
            print("snapshot: git-autosave-binary: popover \(controller.syncPopover.model.summary.headline), lines \(controller.syncPopover.model.summary.lines.map(SyncText.line))")
        } cleanup: { _ in
            guard let controller = workspace?.windows[pullNote], let git = workspace?.git, let work = gitClones?.work,
                  let file = git.status?.conflicts.first
            else { return print("snapshot: git-autosave-binary: no conflict to resolve") }
            // Keep Mine, then Keep Theirs, on the file's line.
            let clicked = clickButton(1, in: controller.syncPopover.window)
            await waitUntil(seconds: 15) { !git.isBusy && !git.isMerging && git.status?.ahead == 0 }
            let theirs = (try? Data(contentsOf: work.appendingPathComponent(file))) == binary("theirs")
            print("snapshot: git-autosave-binary: Keep Theirs clicked \(clicked), file holds theirs \(theirs)")
            controller.syncPopover.close()
            autoSaveReport("git-autosave-binary, kept theirs", controller)
        },
        gitPullStep("git-autosave-switch", window: { _ in nil }) { _ in
            guard let (controller, git) = await openForAutoSave("git-autosave-switch"), let output,
                  let work = gitClones?.work
            else { return }
            git.autoSave.idlePeriod = .seconds(300)
            type("\nTyped before opening another folder \(stamp()).", in: controller)
            await open { try SnapshotFixtures.makeFolder(in: output.appendingPathComponent("fixtures/git-autosave-switch")) }
            await waitUntil(seconds: 10) { TerminationHold.count == 0 }
            let state = await Task.detached { () -> String in
                guard let repository = try? GitRepository.open(work), let status = try? repository.status() else {
                    return "unreadable"
                }
                return "ahead \(status.ahead), changes \(status.changes.count), state \(status.state)"
            }.value
            print("snapshot: git-autosave-switch: after opening another folder, the clone has \(state), terminations held \(TerminationHold.count)")
        },
        gitPullStep("git-autosave-opening", window: { _ in nil }) { _ in
            guard let workspace, let work = gitClones?.work else { return }
            workspace.allowsAutomaticSaving = true
            let line = "Written while the folder opens \(stamp()).\n"
            let url = work.appendingPathComponent(pullNote)
            let disk = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            try? (disk + line).write(to: url, atomically: true, encoding: .utf8)
            workspace.open(folder: work)
            guard let git = workspace.git else { return }
            let opening = git.isBusy && !git.isRepository
            var ended = false
            let started = Date()
            let saving = git.saveBeforeLeaving(limit: .seconds(5)) { ended = true }
            await waitUntil(seconds: 10) { ended }
            await saving?.value
            let state = await Task.detached { () -> String in
                guard let repository = try? GitRepository.open(work), let status = try? repository.status() else {
                    return "unreadable"
                }
                return "ahead \(status.ahead), changes \(status.changes.count)"
            }.value
            print("snapshot: git-autosave-opening: asked while opening \(opening), save started \(saving != nil), ended after \(String(format: "%.2f", Date().timeIntervalSince(started))) s, clone has \(state), terminations held \(TerminationHold.count)")
        },
        gitPullStep("git-relaunch") { _ in
            await openWorkClone()
            guard let controller = workspace?.windows[pullNote], let git = workspace?.git else { return }
            await waitUntil(seconds: 10) { git.pullSchedule.lastPull != nil && !git.isBusy }
            autoSaveReport("git-relaunch, opened", controller)
            git.syncNow()
            try? await Task.sleep(for: .milliseconds(200))
            await waitUntil(seconds: 10) { !git.isBusy }
            autoSaveReport("git-relaunch, synced", controller)
        },
        gitPullStep("git-manual-quit") { _ in
            guard let (controller, _) = await openForAutoSave("git-manual-quit") else { return }
            workspace?.preferences.autoSave = false
            quitsLikeTheApp = true
            let line = "Typed before quitting with automatic saving off \(stamp())."
            type("\n\(line)", in: controller)
            print("snapshot: git-manual-quit: typed \"\(line)\", edited \(controller.session.isEdited)")
        },
        gitPullStep("git-quit") { _ in
            guard let (controller, _) = await openForAutoSave("git-quit") else { return }
            quitsLikeTheApp = true
            let line = "Typed just before quitting \(stamp())."
            type("\n\(line)", in: controller)
            print("snapshot: git-quit: typed \"\(line)\", edited \(controller.session.isEdited)")
        },
    ] }

    /// Opens the user's clone with automatic saving allowed and a pause of five seconds before committing, once the
    /// pull made on opening has ended.
    private static func openForAutoSave(_ name: String) async -> (NoteWindowController, GitController)? {
        workspace?.allowsAutomaticSaving = true
        await openWorkClone()
        guard let controller = workspace?.windows[pullNote], let git = workspace?.git else {
            print("snapshot: \(name): no note")
            return nil
        }
        await waitUntil(seconds: 10) { git.pullSchedule.lastPull != nil && !git.isBusy }
        git.autoSave.idlePeriod = .seconds(5)
        caretAtEnd(controller.editor)
        return (controller, git)
    }

    private static func autoSaveReport(_ name: String, _ controller: NoteWindowController) {
        let git = workspace?.git
        let status = git?.status.map { "ahead \($0.ahead), behind \($0.behind), changes \($0.changes.count), state \($0.state)" } ?? "none"
        print("snapshot: \(name): edited \(controller.session.isEdited), \(status), indicator \(controller.editor.indicator.state), problem \(git?.problem.map { "\($0)" } ?? "none"), terminations held \(TerminationHold.count)")
    }

    /// Bytes that read as binary, different for each `label`.
    private static func binary(_ label: String) -> Data {
        Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0x00]) + Data(label.utf8) + Data([0x00, 0xFF])
    }

    /// In the other clone: brings in the remote's changes, writes `bytes` to `file`, commits and pushes.
    private static func pushFromOtherClone(file: String, bytes: Data) async -> Bool {
        guard let other = gitClones?.other else { return false }
        let done = await Task.detached { () -> String in
            do {
                guard let repository = try GitRepository.open(other) else { return "not a repository" }
                let identity = GitIdentity(name: "Test Writer", email: "writer@example.invalid")
                let context: @Sendable () throws -> TransportContext = { TransportContext(client: URLSessionSmartHTTPClient()) }
                _ = try SyncEngine.run(SyncRequest(commitMessage: nil, identity: identity, push: false), in: repository, context: context)
                try bytes.write(to: other.appendingPathComponent(file))
                let report = try SyncEngine.run(
                    SyncRequest(commitMessage: "Update \(file)", identity: identity, push: true), in: repository, context: context)
                return report.pushed ? "pushed" : "not pushed: \(String(describing: report.integrate))"
            } catch {
                return "failed: \(error)"
            }
        }.value
        print("snapshot: other clone: \(file): \(done)")
        return done == "pushed"
    }

    /// Clicks the `index`th button of `window`, counted from the top left, through the window's own event handling,
    /// as the pointer would. Buttons are found by the focus rings the hosted views keep for them. Returns false when
    /// there is no such button.
    private static func clickButton(_ index: Int, in window: NSWindow?) -> Bool {
        guard let window, let root = window.contentView else { return false }
        var views: [NSView] = [root]
        var frames: [NSRect] = []
        while !views.isEmpty {
            let next = views.removeFirst()
            if String(describing: Swift.type(of: next)).contains("FocusRing") { frames.append(next.convert(next.bounds, to: nil)) }
            views.append(contentsOf: next.subviews)
        }
        let ordered = frames.sorted { $0.maxY != $1.maxY ? $0.maxY > $1.maxY : $0.minX < $1.minX }
        guard ordered.indices.contains(index) else { return false }
        let point = NSPoint(x: ordered[index].midX, y: ordered[index].midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            else { return false }
            window.sendEvent(event)
        }
        return true
    }

    private static var perf: Step {
        note("perf", "long.md", snaps: false) { _ in
            guard let output, let workspace else { return }
            // Tables are typed into twice: below the table, where its grid stays as it is, and inside it, where it
            // shows as its rows.
            let runs: [(name: String, note: String, after: String?, erasing: Bool, source: Bool)] = [
                ("long", "long", nil, false, false), ("table-after", "table", "The en", false, false),
                ("table-inside", "table", "| 10", true, false), ("code", "code", nil, false, false),
                ("source-long", "long", nil, false, true), ("source-huge", "huge", nil, false, true),
                ("table-3000-after", "table-3000", "The en", false, false),
                ("table-3000-inside", "table-3000", "| 1500", true, false),
                ("math", "math-examples", "The area of a circle is", false, false),
            ]
            // The app never comes to the front here: without this, the system may throttle it as a background app
            // part way through a run, and keys then take several times longer than in the frontmost app.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .latencyCritical], reason: "Timing keystrokes")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            // `ANCLA_PERF=tables` skips the typing runs.
            let typing = ProcessInfo.processInfo.environment["ANCLA_PERF"] != "tables"
            for run in runs where typing {
                workspace.openNote(path: "\(run.note).md")
                guard let editor = workspace.windows["\(run.note).md"]?.editor else { continue }
                editor.setMode(run.source ? .source : .styled)
                await settle(editor)
                let probe = PerfProbe()
                PerfProbe.shared = probe
                // The megabyte note takes longer to parse than a keystroke interval: keys come slower, so each
                // rendering is applied and measured.
                let huge = run.note == "huge"
                await probe.run(on: editor, count: huge ? 30 : 200, interval: .milliseconds(huge ? 1500 : 80),
                                output: output, name: run.name,
                                after: run.after, erasing: run.erasing)
                PerfProbe.shared = nil
            }
            await tableCaret(note: "table", output: output)
            await tableCaret(note: "table-3000", output: output)
            await tableScrolling(output: output)
        }
    }

    /// Moves the caret into the table of `note` and out of it, ten times each way: out of an unchanged table, its
    /// laid-out grid is reused; out of a table just typed into, it is laid out again. Writes the times, each from the
    /// selection change to the page drawn, to `perf-<note>-caret.txt`.
    private static func tableCaret(note: String, output: URL) async {
        guard let workspace else { return }
        workspace.openNote(path: "\(note).md")
        guard let controller = workspace.windows["\(note).md"] else { return }
        let editor = controller.editor
        let textView = editor.textView
        await settle(editor)
        let text = textView.string as NSString
        let inside = text.range(of: "| 20 |").location + 2
        let outside = text.range(of: "The end").location + 2
        await show(controller, from: "| 10 |", caret: nil)
        let probe = PerfProbe()
        PerfProbe.shared = probe
        defer { PerfProbe.shared = nil }
        let clock = ContinuousClock()
        var entering: [Duration] = []
        var leaving: [Duration] = []
        var leavingEdited: [Duration] = []
        for round in 0..<20 {
            textView.setSelectedRange(NSRange(location: outside, length: 0))
            await settle(editor)
            try? await Task.sleep(for: .milliseconds(50))
            var start = clock.now
            textView.setSelectedRange(NSRange(location: inside, length: 0))
            textView.displayIfNeeded()
            entering.append(clock.now - start)
            let edits = round >= 10
            if edits {
                textView.insertText("a", replacementRange: textView.selectedRange())
                await settle(editor)
                textView.deleteBackward(nil)
                await settle(editor)
            }
            try? await Task.sleep(for: .milliseconds(50))
            start = clock.now
            textView.setSelectedRange(NSRange(location: outside, length: 0))
            textView.displayIfNeeded()
            if edits { leavingEdited.append(clock.now - start) } else { leaving.append(clock.now - start) }
        }
        let report = "\(note) caret:\n" + probe.report(["table content", "table layout or lookup", "table attributes"], extra: [
            ("caret into the table + display", entering), ("caret out of the table + display", leaving),
            ("caret out after typing in it + display", leavingEdited),
        ]) + "\n"
        print(report)
        fflush(stdout)
        try? Data(report.utf8).write(to: output.appendingPathComponent("perf-\(note)-caret.txt"))
    }

    /// Opens the note with a table of 3000 rows, styles it all, then scrolls through it a page at a time; writes
    /// the times to `perf-table-3000-scroll.txt`.
    private static func tableScrolling(output: URL) async {
        guard let workspace else { return }
        workspace.openNote(path: "table-3000.md")
        guard let controller = workspace.windows["table-3000.md"], let scrollView = controller.editor.textView.enclosingScrollView
        else { return }
        let editor = controller.editor
        await settle(editor)
        let clock = ContinuousClock()
        var applied = false
        editor.onApply = { _ in applied = true }
        let full = clock.now
        editor.renderAll()
        await waitUntil(seconds: 10) { applied }
        let restyle = clock.now - full
        editor.onApply = nil
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: -scrollView.contentInsets.top))
        scrollView.reflectScrolledClipView(clip)
        var pages: [Duration] = []
        for _ in 0..<60 {
            let start = clock.now
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + clip.bounds.height))
            scrollView.reflectScrolledClipView(clip)
            editor.textView.displayIfNeeded()
            pages.append(clock.now - start)
        }
        // Ten widths twice, each laid out and drawn, and the memory the process keeps after each round.
        let before = footprint()
        var tenWidths: UInt64 = 0
        if let window = controller.window {
            let frame = window.frame
            for step in 1...20 {
                if step == 11 { tenWidths = footprint() }
                window.setFrame(NSRect(x: frame.minX, y: frame.minY, width: frame.width - CGFloat((step - 1) % 10 * 30 + 30),
                                       height: frame.height), display: true)
                await settle(editor)
                editor.textView.displayIfNeeded()
            }
            window.setFrame(frame, display: true)
            await settle(editor)
        }
        let after = footprint()
        let megabytes = { (bytes: UInt64) in String(format: "%.1f MB", Double(bytes) / 1_048_576) }
        let report = "table-3000 scroll:\n" + PerfProbe().report([], extra: [
            ("render and style the whole note", [restyle]), ("page scroll + display", pages),
        ]) + "\nfootprint before resizing \(megabytes(before)), after ten widths \(megabytes(tenWidths)), after the same ten again \(megabytes(after))\n"
        print(report)
        fflush(stdout)
        try? Data(report.utf8).write(to: output.appendingPathComponent("perf-table-3000-scroll.txt"))
    }

    /// The note the memory step opens: `ANCLA_MEMORY=1` opens the long note, `ANCLA_MEMORY=<name>` the fixture
    /// `<name>.md` (`table-3000`, `wide-table-3000`, each also with `-plain`), and `ANCLA_MEMORY=<name>:source`
    /// shows it as plain markdown.
    nonisolated static var memoryNote: (path: String, source: Bool)? {
        guard let value = ProcessInfo.processInfo.environment["ANCLA_MEMORY"], !value.isEmpty else { return nil }
        if value == "1" { return ("long.md", false) }
        let source = value.hasSuffix(":source")
        return ((source ? String(value.dropLast(7)) : value) + ".md", source)
    }

    /// With `ANCLA_MEMORY` set: a note open and left alone for ten seconds, then the memory the process uses.
    private static var memory: Step {
        let (path, source) = memoryNote ?? ("long.md", false)
        return note("memory", path, snaps: false) { controller in
            if source { controller.editor.setMode(.source) }
            await settle(controller.editor)
            let opened = footprint()
            await scrollThrough(controller)
            let scrolled = footprint()
            print("snapshot: memory: idle for 10 s")
            fflush(stdout)
            try? await Task.sleep(for: .seconds(10))
            let megabytes = { (bytes: UInt64) in String(format: "%.1f MB", Double(bytes) / 1_048_576) }
            var heap = malloc_statistics_t()
            malloc_zone_statistics(nil, &heap)
            print("snapshot: memory: \(path)\(source ? " as source" : "") open: footprint \(megabytes(opened)), "
                  + "scrolled through: \(megabytes(scrolled)), idle 10 s: \(megabytes(footprint())), "
                  + "heap in use \(megabytes(UInt64(heap.size_in_use)))")
            fflush(stdout)
        }
    }

    /// Draws every page of the note once, from the top down, then goes back to the top.
    private static func scrollThrough(_ controller: NoteWindowController) async {
        guard let scrollView = controller.editor.textView.enclosingScrollView else { return }
        let clip = scrollView.contentView
        let top = -scrollView.contentInsets.top
        while clip.bounds.maxY < controller.editor.textView.frame.maxY {
            clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + clip.bounds.height))
            scrollView.reflectScrolledClipView(clip)
            controller.editor.textView.displayIfNeeded()
        }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: top))
        scrollView.reflectScrolledClipView(clip)
        controller.editor.textView.displayIfNeeded()
        await settle(controller.editor)
    }

    /// The memory the process uses, as Activity Monitor counts it.
    private static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    // MARK: - Actions

    private static func type(_ text: String, in controller: NoteWindowController) {
        let textView = controller.editor.textView
        textView.insertText(text, replacementRange: textView.selectedRange())
    }

    /// Puts the caret `offset` characters into the first occurrence of `text`.
    private static func caret(in controller: NoteWindowController, after text: String, offset: Int) {
        let textView = controller.editor.textView
        let range = (textView.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return print("snapshot: no \"\(text)\" in the note") }
        textView.setSelectedRange(NSRange(location: range.location + offset, length: 0))
    }

    /// Scrolls the note so the line holding `text` is the first on the page, with the caret at the end of the note
    /// or two characters into `caret`.
    private static func show(_ controller: NoteWindowController, from text: String, caret: String?) async {
        let string = controller.editor.textView.string as NSString
        let line = string.range(of: text)
        guard line.location != NSNotFound else { return print("snapshot: no \"\(text)\" in the note") }
        let target = caret.map { string.range(of: $0) }
        let selection = target.map { $0.location == NSNotFound ? string.length : $0.location + 2 } ?? string.length
        controller.editor.scroll(to: .location(NoteLocation(
            path: controller.session.path, selection: selection, scrollOffset: line.location)))
        await settle(controller.editor)
        try? await Task.sleep(for: .milliseconds(300))
    }

    private static func caretAtEnd(_ editor: EditorViewController) {
        let end = (editor.textView.string as NSString).length
        editor.textView.setSelectedRange(NSRange(location: end, length: 0))
    }

    /// Shows the explanation of the link under `text`, as a pointer resting on it would.
    private static func hover(_ editor: EditorViewController, text: String) {
        guard let point = point(editor.textView, of: text), let hit = editor.link(at: point) else {
            return print("snapshot: no link under \"\(text)\"")
        }
        editor.showHoverLabel(for: hit)
    }

    /// Makes the window `height` points tall and waits for the page to settle.
    private static func shorten(_ controller: NoteWindowController, to height: CGFloat) async {
        guard let window = controller.window else { return }
        window.setContentSize(NSSize(width: window.contentLayoutRect.width, height: height))
        await passEvent()
        await settle(controller.editor)
    }

    /// Shows the preview of the link under `text`, as a pointer resting on it would, and checks that it shows,
    /// starts with `starts`, stays inside the window and leaves the link uncovered.
    private static func preview(_ editor: EditorViewController, text: String, step: String, starts: String) async {
        let range = (editor.textView.string as NSString).range(of: text)
        if range.location != NSNotFound {
            editor.textView.scrollRangeToVisible(range)
            await passEvent()
        }
        guard let point = point(editor.textView, of: text), let hit = editor.link(at: point) else {
            return check(false, step, "link found")
        }
        await editor.showLinkPreviewNow(for: hit)
        let shown = editor.linkPreview
        check(!shown.isHidden, step, "preview shows")
        let help = shown.accessibilityHelp() ?? ""
        check(help.hasPrefix(starts.drop(while: { $0 == "#" || $0 == " " })), step, "starts with \(starts)")
        guard let content = editor.view.window?.contentView, let window = content.window else { return }
        let inside = content.bounds.contains(shown.frame)
        check(inside, step, "inside the window")
        let screen = editor.textView.firstRect(forCharacterRange: hit.textRange, actualRange: nil)
        let link = content.convert(window.convertFromScreen(screen), from: nil)
        let covers = shown.frame.intersects(link)
        check(!covers, step, "link uncovered")
        let flipped = content.isFlipped
        let below = flipped ? shown.frame.minY >= link.maxY : shown.frame.maxY <= link.minY
        print("snapshot: \(step): preview \(shown.frame.size) \(below ? "below" : "above") the link")
    }

    /// Clicks the link under `text` and waits for the note it opens in the same window.
    private static func follow(_ controller: NoteWindowController, link text: String) async {
        let from = controller.session.path
        clickLink(controller.editor, text: text)
        await waitUntil { controller.session.path != from }
        await settle(controller.editor)
        print("snapshot: followed \"\(text)\" from \(from) to \(controller.session.path)")
    }

    /// How far the note list has scrolled: the vertical offset of the scroll view in the window's left half.
    private static func noteListScrollOffset(_ window: NSWindow) -> CGFloat {
        guard let root = window.contentView else { return -1 }
        var stack: [NSView] = [root]
        while let view = stack.popLast() {
            if let scroll = view as? NSScrollView {
                let frame = scroll.convert(scroll.bounds, to: nil)
                if frame.maxX < window.frame.width / 2 { return scroll.contentView.bounds.origin.y }
            }
            stack.append(contentsOf: view.subviews)
        }
        return -1
    }

    private static func openPanels(_ controller: NoteWindowController, sides: [PanelSide] = [.left, .right]) {
        for side in sides { controller.togglePanel(side) }
    }

    /// Moves the pointer to `location`, in window coordinates, as AppKit reports it: the view under it is told the
    /// pointer entered, then the text view, whose tracking area spans its visible rectangle (the part under a
    /// floating panel too), that it moved.
    private static func movePointer(_ controller: NoteWindowController, to location: NSPoint) {
        let time = ProcessInfo.processInfo.systemUptime
        guard let window = controller.window, let content = window.contentView,
              let entered = NSEvent.enterExitEvent(
                with: .cursorUpdate, location: location, modifierFlags: [], timestamp: time,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil),
              let moved = NSEvent.mouseEvent(
                with: .mouseMoved, location: location, modifierFlags: [], timestamp: time,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
        else { return }
        content.hitTest(content.convert(location, from: nil))?.cursorUpdate(with: entered)
        controller.editor.textView.mouseMoved(with: moved)
    }

    /// Pins `sides` and opens them beside the page.
    private static func pinPanels(_ controller: NoteWindowController, sides: [PanelSide] = [.left, .right]) async {
        openPanels(controller, sides: sides)
        for side in sides { controller.panels.model.onTogglePin?(side) }
        await settle(controller.editor)
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Drags the inner edge of `side`'s panel `dx` points with mouse events, as the pointer would.
    private static func dragPanelEdge(_ controller: NoteWindowController, _ side: PanelSide, by dx: CGFloat) async {
        guard let window = controller.window, let edge = controller.panels.innerEdgeInWindow(side) else { return }
        let start = NSPoint(x: edge.x + (side == .left ? -1 : 1), y: edge.y)
        func event(_ type: NSEvent.EventType, _ point: NSPoint) -> NSEvent? {
            NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1)
        }
        for step in 1...8 {
            let point = NSPoint(x: start.x + dx * CGFloat(step) / 8, y: start.y)
            if let drag = event(.leftMouseDragged, point) { NSApp.postEvent(drag, atStart: false) }
        }
        if let up = event(.leftMouseUp, NSPoint(x: start.x + dx, y: start.y)) { NSApp.postEvent(up, atStart: false) }
        let hit = window.contentView?.hitTest(window.contentView!.convert(start, from: nil))
        print("snapshot: drag \(side) edge at \(start) hits \(hit.map { String(describing: Swift.type(of: $0)) } ?? "nothing")")
        if let down = event(.leftMouseDown, start) { window.sendEvent(down) }
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Opens `path` in a window of its own, placed as the step's windows are, and returns it once its text is styled.
    private static func openWindow(_ path: String) async -> NoteWindowController? {
        workspace?.openNote(path: path)
        guard let controller = workspace?.windows[path] else { return nil }
        if let window = controller.window { place(window) }
        await settle(controller.editor)
        try? await Task.sleep(for: .milliseconds(300))
        return controller
    }

    /// Pins both panels and closes them, so the next open places them as pinned panels.
    private static func pinPanelsClosed(_ controller: NoteWindowController) async {
        await pinPanels(controller)
        openPanels(controller)
        try? await Task.sleep(for: .milliseconds(400))
    }

    private static func showQuickOpen(_ controller: NoteWindowController, query: String) {
        controller.showQuickOpen()
        controller.quickOpen.setQuery(query)
    }

    /// Types into the note, then has another program replace its file.
    private static func changeWhileEdited(_ controller: NoteWindowController) async {
        type("Typed before the change.", in: controller)
        write("# Garden diary\n\nWritten by another editor.\n", to: "readme.md")
        await waitUntil { controller.session.diskNotice != nil }
        await settle(controller.editor)
    }

    private static func remove(_ path: String, from controller: NoteWindowController) async {
        guard let root = workspace?.root else { return }
        do { try FileManager.default.removeItem(at: root.appendingPathComponent(path)) } catch {
            print("snapshot: \(error)")
        }
        await waitUntil { controller.session.diskNotice != nil }
        print("snapshot: removed \(path): notice \(controller.session.diskNotice?.text ?? "none")")
    }

    /// Writes `text` to `path` in the open folder, as another program would.
    private static func write(_ text: String, to path: String) {
        do { try workspace?.files?.write(Data(text.utf8), to: path) } catch { print("snapshot: \(error)") }
    }

    private static func read(_ path: String) -> String? {
        (try? workspace?.files?.read(path)).map { String(decoding: $0, as: UTF8.self) }
    }

    /// Opens Settings on `pane` and checks that no control has focus.
    private static func showSettings(_ pane: SettingsPane, step: String) async {
        workspace?.preferences.settingsPane = pane.rawValue
        appDelegate?.showSettings(nil)
        try? await Task.sleep(for: .milliseconds(400))
        guard let window = appDelegate?.settings?.window else { return check(false, step, "Settings opens") }
        let shown = appDelegate?.settings?.pane == pane
        check(shown, step, "Settings shows \(pane.rawValue)")
        checkNoFocus(window, step)
    }

    /// Checks that the window itself, no control in it, is the first responder.
    private static func checkNoFocus(_ window: NSWindow, _ step: String) {
        let responder = window.firstResponder
        let none = responder == nil || responder === window
        check(none, step, "no control has focus, \(responder.map { String(describing: Swift.type(of: $0)) } ?? "nil") has")
    }

    /// Changes the look through the settings and waits until every note window shows it.
    private static func look(
        theme: ThemeName? = nil, appearance: Appearance? = nil, scale: Double? = nil
    ) async {
        guard let preferences = workspace?.preferences else { return }
        if let theme { preferences.theme = theme }
        if let appearance { preferences.appearance = appearance }
        if let scale { preferences.textScale = scale }
        await restyled()
    }

    /// Narrows the window to 420 points and waits for the page to settle.
    private static func narrow(_ controller: NoteWindowController) async {
        guard let window = controller.window else { return }
        window.setContentSize(NSSize(width: 420, height: window.contentLayoutRect.height))
        window.contentView?.layoutSubtreeIfNeeded()
        await passEvent()
        await settle(controller.editor)
    }

    /// The left edge of the first character of `text`, in the text view's coordinates.
    private static func left(_ textView: NSTextView, of text: String) -> CGFloat {
        guard let window = textView.window else { return -1 }
        let range = (textView.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return -1 }
        let screenRect = textView.firstRect(forCharacterRange: NSRange(location: range.location, length: 1), actualRange: nil)
        return textView.convert(window.convertFromScreen(screenRect), from: nil).minX
    }

    /// Checks that every line of every code block ends inside the column, short of the block's right padding.
    private static func checkCodeFits(_ editor: EditorViewController, _ step: String) {
        guard let rendering = editor.applier.rendering, let layout = editor.textView.textLayoutManager,
              let content = layout.textContentManager, let container = layout.textContainer
        else { return check(false, step, "the page is laid out") }
        var widest: CGFloat = 0
        var blocks = 0
        for run in rendering.plan.runs {
            guard case .codeBlock = run.role,
                  let start = content.location(content.documentRange.location, offsetBy: run.range.location),
                  let end = content.location(content.documentRange.location, offsetBy: run.range.end)
            else { continue }
            blocks += 1
            layout.enumerateTextLayoutFragments(from: start, options: [.ensuresLayout]) { fragment in
                guard fragment.rangeInElement.location.compare(end) == .orderedAscending else { return false }
                for line in fragment.textLineFragments {
                    widest = max(widest, fragment.layoutFragmentFrame.minX + line.typographicBounds.minX
                                 + line.typographicBounds.width)
                }
                return true
            }
        }
        let limit = container.size.width - container.lineFragmentPadding
        print("snapshot: \(step): \(blocks) code blocks, widest line reaches \(widest) of \(limit)")
        check(blocks > 0 && widest <= limit + 0.5, step, "every code line ends inside the column")
    }

    /// Checks that each code block's fill and each grid has at least a blank line's room above and below it, to the
    /// nearest line of text, whether or not the note leaves a blank line there; and that a block's fill holds only
    /// its own lines.
    private static func checkBlockRoom(_ editor: EditorViewController, _ step: String, blocks count: Int) {
        guard let layout = editor.textView.textLayoutManager else { return check(false, step, "the page is laid out") }
        layout.ensureLayout(for: layout.documentRange)
        var fragments: [NSTextLayoutFragment] = []
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: []) { fragment in
            fragments.append(fragment)
            return true
        }
        func text(_ fragment: NSTextLayoutFragment) -> NSAttributedString? {
            (fragment.textElement as? NSTextParagraph)?.attributedString
        }
        // A line of text: not blank, not collapsed, not part of a block.
        func isText(_ fragment: NSTextLayoutFragment) -> Bool {
            guard let string = text(fragment), fragment.layoutFragmentFrame.height >= 1 else { return false }
            if string.length > 0, string.attribute(.anclaBlock, at: 0, effectiveRange: nil) != nil { return false }
            return !string.string.trimmingCharacters(in: CharacterSet(charactersIn: " \t\r\n>")).isEmpty
        }
        let needed = editor.applier.theme.blankLine - 0.5
        var blocks = 0
        var tight: [String] = []
        for (index, fragment) in fragments.enumerated() {
            guard let block = fragment as? BlockLayoutFragment, let string = text(fragment), string.length > 0 else {
                continue
            }
            let decoration = string.attribute(.anclaBlock, at: 0, effectiveRange: nil)
            let frame = fragment.layoutFragmentFrame
            let name = string.string.trimmingCharacters(in: .whitespacesAndNewlines)
            var top: CGFloat?
            var bottom: CGFloat?
            if let code = decoration as? CodeBlockDecoration {
                if code.isFirst { top = frame.minY + block.codeMargins.above }
                if code.isLast { bottom = frame.maxY - block.codeMargins.below }
                if code.isLast, string.attribute(.font, at: string.length - 1, effectiveRange: nil) as? NSFont
                    != editor.applier.theme.codeFont, name != "```" {
                    tight.append("\(name) is not code")
                }
            } else if let row = decoration as? TableRowDecoration, let table = row.table {
                if row.row == 0 { top = frame.minY + (block.tableRowTop ?? 0) }
                // The grid ends where the line's spacing after it starts, the margin included.
                let style = string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
                if row.row == table.rows.count - 1 { bottom = frame.maxY - (style?.paragraphSpacing ?? 0) }
            } else {
                continue
            }
            if let top {
                blocks += 1
                if let above = fragments[..<index].last(where: isText), top - above.layoutFragmentFrame.maxY < needed {
                    tight.append("above \(name): \(top - above.layoutFragmentFrame.maxY)")
                }
            }
            if let bottom, let below = fragments[(index + 1)...].first(where: isText),
               below.layoutFragmentFrame.minY - bottom < needed {
                tight.append("below \(name): \(below.layoutFragmentFrame.minY - bottom)")
            }
        }
        print("snapshot: \(step): \(blocks) blocks, \(tight.count) short of \(needed + 0.5) points: \(tight)")
        check(blocks == count && tight.isEmpty, step, "\(count) blocks keep a blank line's room from the text")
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

    // MARK: - Waiting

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

    /// Waits up to three seconds (or `seconds`) for `condition`, long enough for a batch of file events.
    private static func waitUntil(seconds: Int = 3, _ condition: @MainActor () -> Bool) async {
        for _ in 0..<(seconds * 20) where !condition() {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// Waits until the editor's text has its rendering applied.
    private static func settle(_ editor: EditorViewController) async {
        for _ in 0..<100 where editor.applier.rendering?.version != editor.version {
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Waits until every note window shows the settings' look, and says whether it does.
    private static func restyled() async {
        guard let workspace else { return }
        // The workspace hears of a settings change on the next turn of the main actor.
        try? await Task.sleep(for: .milliseconds(100))
        for controller in workspace.windows.values { await settle(controller.editor) }
        let wanted = ThemeAttributes.current(workspace.preferences)
        let windows = workspace.windows.values
        let matching = windows.filter { $0.editor.applier.theme.looksLike(wanted) }.count
        let colours = windows.filter { $0.navigation.tint == wanted.muted }.count
        if matching != windows.count || colours != windows.count {
            print("snapshot: look \(wanted.theme.name.rawValue) \(wanted.variant.rawValue) \(wanted.scale): \(matching) of \(windows.count) windows restyled, \(colours) arrows tinted")
        }
    }

    // MARK: - Documentation

    /// The size of a whole-window picture in the documentation, in points.
    private static let docsWindow = NSSize(width: 900, height: 560)

    /// A step for the documentation's pictures by day and by night, `docs-<name>-day` and `docs-<name>-night`: the
    /// garden notes with `path` open in a window of `size` points, in the night look for the night step. `window`
    /// and `crop` choose what is photographed.
    private static func docs(
        _ name: String, _ path: String = "readme.md", size: NSSize = docsWindow, atRest: Bool = false,
        window: (@MainActor (NoteWindowController) -> NSWindow?)? = nil,
        crop: (@MainActor (NoteWindowController) -> NSRect?)? = nil,
        cleanup: @escaping @MainActor (NoteWindowController) async -> Void = { _ in },
        _ setup: @escaping @MainActor (NoteWindowController) async -> Void
    ) -> [Step] {
        [Appearance.day, .night].map { appearance in
            Step(
                name: "docs-\(name)-\(appearance.rawValue)", folder: .docs(path),
                window: { controller in controller.flatMap { window?($0) ?? $0.window } },
                crop: { controller in controller.flatMap { crop?($0) } }, atRest: atRest,
                setup: { controller in
                    guard let controller else { return }
                    shownAppURL = URL(fileURLWithPath: "/Applications/Ancla.app")
                    if appearance == .night { await look(appearance: .night) }
                    await resize(controller, to: size)
                    await setup(controller)
                },
                cleanup: { controller in if let controller { await cleanup(controller) } })
        }
    }

    /// Makes the note window `size` points, keeps it on the dense screen and lets the page settle.
    private static func resize(_ controller: NoteWindowController, to size: NSSize) async {
        guard let window = controller.window else { return }
        window.setContentSize(size)
        place(window)
        window.contentView?.layoutSubtreeIfNeeded()
        await passEvent()
        await settle(controller.editor)
    }

    /// The frame of `view` in its window's coordinates.
    private static func frameInWindow(_ view: NSView) -> NSRect {
        view.convert(view.bounds, to: nil)
    }

    /// The rectangle of the first occurrence of `text` on the page, in window coordinates.
    private static func textFrame(_ editor: EditorViewController, _ text: String) -> NSRect? {
        let textView = editor.textView
        guard let window = textView.window else { return nil }
        let range = (textView.string as NSString).range(of: text)
        guard range.location != NSNotFound else { return nil }
        return window.convertFromScreen(textView.firstRect(forCharacterRange: range, actualRange: nil))
    }

    /// The left and right edges of the text column, in window coordinates; its top and height mean nothing.
    private static func columnFrame(_ editor: EditorViewController) -> NSRect {
        let textView = editor.textView
        let width = textView.textContainer?.size.width ?? textView.bounds.width
        let origin = textView.textContainerOrigin
        return textView.convert(NSRect(x: origin.x, y: textView.visibleRect.minY, width: width, height: 1), to: nil)
    }

    /// `rects` together, padded by `padding` and widened to `minimumWidth` around their middle, kept inside the
    /// window's content below the title bar.
    private static func around(
        _ rects: [NSRect], in controller: NoteWindowController, padding: CGFloat = 36, minimumWidth: CGFloat = 0
    ) -> NSRect? {
        guard let first = rects.first, let window = controller.window else { return nil }
        var area = rects.dropFirst().reduce(first) { $0.union($1) }.insetBy(dx: -padding, dy: -padding)
        if area.width < minimumWidth { area = area.insetBy(dx: (area.width - minimumWidth) / 2, dy: 0) }
        let content = window.contentLayoutRect
        if area.minX < content.minX { area.origin.x = content.minX }
        if area.maxX > content.maxX { area.origin.x = content.maxX - area.width }
        return area.intersection(content).integral
    }

    /// The garden folder's remote on GitHub, as the documentation shows it.
    private static let docsRemote = RemoteInfo(
        name: "origin", url: RemoteURL("https://github.com/rowan-gardener/garden.git"),
        pushURL: RemoteURL("https://github.com/rowan-gardener/garden.git"), remoteBranch: "main", hasUpstream: true)

    /// The garden folder's remote on another host.
    private static let docsOtherRemote = RemoteInfo(
        name: "origin", url: RemoteURL("https://git.example.com/rowan/garden.git"),
        pushURL: RemoteURL("https://git.example.com/rowan/garden.git"), remoteBranch: "main", hasUpstream: true)

    /// The garden folder in the middle of a merge that stopped on the harvest log.
    private static var docsConflict: GitController.SnapshotState {
        .init(status: gitStatus(conflicts: ["harvest-log.md"], state: .merging), remote: docsRemote, canUndoMerge: true)
    }

    /// Opens the indicator's popover and lets it draw.
    private static func showPopover(_ controller: NoteWindowController) async {
        controller.showSyncPopover()
        await waitUntil { controller.syncPopover.isShown }
        try? await Task.sleep(for: .milliseconds(300))
    }

    /// Opens Settings on `pane` over the garden folder.
    private static func docsSettings(_ name: String, _ pane: SettingsPane, state: GitController.SnapshotState? = nil) -> [Step] {
        docs(name, window: { _ in appDelegate?.settings?.window }) { _ in
            if let state { await showGit(state) }
            await showSettings(pane, step: name)
        }
    }

    /// Pictures of the garden notes for the documentation, by day and by night. Windows show the page alone or
    /// with the note list; the backlinks panel shows cut out of its window.
    private static var docs: [Step] {
        let start: [[Step]] = [
            docs("open-a-folder-welcome", size: NSSize(width: 640, height: 400), window: { _ in workspace?.welcomeWindow }) {
                controller in
                controller.window?.close()
                workspace?.showWelcome(.start)
                guard let welcome = workspace?.welcomeWindow else { return }
                welcome.setContentSize(NSSize(width: 640, height: 400))
                place(welcome)
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("index-note", atRest: true) { controller in
                await settle(controller.editor)
            },
            docs("open-a-folder-list", atRest: true) { controller in
                await pinPanels(controller, sides: [.left])
                controller.panels.model.expand("beds")
                controller.panels.model.expand("recipes")
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("open-a-folder-start-history", window: { $0.syncPopover.window }, cleanup: { $0.syncPopover.close() }) {
                controller in
                await showGit(.init(status: nil, canStartHistory: true))
                await showPopover(controller)
            },
        ]
        let writing: [[Step]] = [
            docs("writing-markup", "beds/tomatoes.md", atRest: true) { controller in
                caret(in: controller, after: "every week", offset: 2)
                await settle(controller.editor)
            },
            docs("writing-frame", "beds/tomatoes.md", atRest: true) { controller in
                caret(in: controller, after: "Plum Yellow", offset: 2)
                await settle(controller.editor)
                // The scroller a taller table brings up fades out first.
                try? await Task.sleep(for: .seconds(2))
            },
            docs("writing-source", "beds/tomatoes.md") { controller in
                controller.toggleSourceMode()
                await settle(controller.editor)
                controller.editor.textView.setSelectedRange(NSRange(location: 0, length: 0))
                controller.editor.textView.scrollToBeginningOfDocument(nil)
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("writing-panels", "beds/tomatoes.md", atRest: true) { controller in
                await pinPanels(controller, sides: [.left])
                controller.panels.model.expand("beds")
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("writing-notice", "watering.md", size: NSSize(width: 900, height: 300)) { controller in
                caret(in: controller, after: "Changed after", offset: 0)
                type("Two minutes a day in August. ", in: controller)
                write(read("watering.md").map { $0 + "\nThe timer battery was changed in June.\n" } ?? "", to: "watering.md")
                await waitUntil { controller.session.diskNotice != nil }
                await settle(controller.editor)
                await show(controller, from: "# Watering", caret: nil)
            },
        ]
        let links: [[Step]] = [
            docs("links-preview", atRest: true, cleanup: { $0.editor.hideHoverLabel() }) { controller in
                await settle(controller.editor)
                await preview(controller.editor, text: "tomatoes", step: "docs-links-preview", starts: "# Tomatoes")
            },
            docs("links-broken", "beds/tomatoes.md", size: NSSize(width: 680, height: 420), atRest: true, crop: { controller in
                let label = controller.editor.hoverLabel
                let editor = controller.editor
                guard let first = textFrame(editor, "Planted out"), let last = textFrame(editor, "open."),
                      let link = textFrame(editor, "last frost"), !label.isHidden else { return nil }
                guard var area = around([first, last, link, frameInWindow(label)], in: controller),
                      let content = controller.window?.contentLayoutRect else { return nil }
                let column = columnFrame(editor)
                area.origin.x = column.minX - 36
                area.size.width = column.width + 72
                return area.intersection(content).integral
            }, cleanup: { $0.editor.hideHoverLabel() }) { controller in
                await settle(controller.editor)
                hover(controller.editor, text: "last frost")
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("links-backlinks", "beds/tomatoes.md", atRest: true, crop: { controller in
                // The panel from just above its heading to below its last entry, without its edge.
                let panel = frameInWindow(controller.panels.panelContent(.right))
                return NSRect(x: panel.minX + 1, y: panel.maxY - 300, width: panel.width - 1, height: 264)
            }) { controller in
                await pinPanels(controller, sides: [.right])
            },
        ]
        let changes = [
            GitChange(path: "beds/tomatoes.md", kind: .modified), GitChange(path: "layout/beds.png", kind: .added),
            GitChange(path: "recipes/chutney.md", kind: .added),
        ]
        let saving: [[Step]] = [
            docs("saving-popover", window: { $0.syncPopover.window }, cleanup: { $0.syncPopover.close() }) { controller in
                await showGit(.init(
                    status: gitStatus(changes: changes, ahead: 1), remote: docsRemote,
                    lastSynced: Date(timeIntervalSinceNow: -180)))
                await showPopover(controller)
            },
            docs("conflicts-note", "harvest-log.md", size: NSSize(width: 900, height: 300)) { controller in
                write(SnapshotDocsFixture.harvestLogInConflict, to: "harvest-log.md")
                await waitUntil { controller.editor.textView.string == SnapshotDocsFixture.harvestLogInConflict }
                await settle(controller.editor)
                await showGit(docsConflict)
                await show(controller, from: "# Harvest log", caret: nil)
            },
            docs("conflicts-popover", "harvest-log.md", window: { $0.syncPopover.window }, cleanup: {
                $0.syncPopover.close()
            }) { controller in
                await showGit(docsConflict)
                await showPopover(controller)
            },
        ]
        let drawn: [[Step]] = [
            docs("images-page", "layout.md", atRest: true) { controller in
                try? await Task.sleep(for: .milliseconds(500))
                await settle(controller.editor)
            },
            docs("math-page", "spacing.md", size: NSSize(width: 900, height: 500), atRest: true) { controller in
                await settle(controller.editor)
            },
            docs("math-editing", "spacing.md", size: NSSize(width: 680, height: 420), atRest: true) { controller in
                caret(in: controller, after: "\\frac{w", offset: 2)
                await settle(controller.editor)
            },
            docs("diagrams-page", "season-plan.md", size: NSSize(width: 900, height: 420), atRest: true) { controller in
                await waitUntil(seconds: 10) { !controller.editor.diagrams.isBusy }
                await settle(controller.editor)
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("diagrams-editing", "season-plan.md", size: NSSize(width: 680, height: 420)) { controller in
                await showDiagrams(controller, from: "# Season plan", caret: "Transplant")
            },
            docs("markdown-page", "watering.md", size: NSSize(width: 900, height: 760), atRest: true) { controller in
                await settle(controller.editor)
            },
        ]
        let finding: [[Step]] = [
            docs("tags-and-search-quick-open", atRest: true, cleanup: { $0.quickOpen.close(restoringFocus: false) }) {
                controller in
                showQuickOpen(controller, query: "re")
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("tags-and-search-search", "season-plan.md", atRest: true) { controller in
                await pinPanels(controller, sides: [.left])
                await searchNotes(controller, "seed")
            },
            docs("tags-and-search-tags", "beds/beans.md", atRest: true) { controller in
                await pinPanels(controller, sides: [.left])
                controller.toggleTags()
                await waitUntil { controller.panels.model.tagsRead }
                try? await Task.sleep(for: .milliseconds(300))
            },
        ]
        let moving: [[Step]] = [
            docs("moving-notes-rename", "beds/herbs.md", cleanup: { $0.panels.renameField?.finish(nil) }) { controller in
                await showListRow(controller, "beds/herbs.md")
                controller.beginRename("beds/herbs.md", isFolder: false)
                try? await Task.sleep(for: .milliseconds(300))
            },
            docs("moving-notes-update-links", "beds/herbs.md", window: { $0.window?.attachedSheet }, cleanup: {
                endSheet($0)
            }) { controller in
                await showListRow(controller, "beds/herbs.md")
                await waitUntil { controller.window?.attachedSheet == nil }
                await waitUntil { workspace?.isIndexing == false }
                controller.rename("beds/herbs.md", isFolder: false, typed: "kitchen herbs")
                await waitUntil(seconds: 5) { controller.window?.attachedSheet != nil }
                check(controller.window?.attachedSheet != nil, "docs-moving-notes-update-links", "renaming asks first")
                await settleSheet(controller)
            },
            docs("moving-notes-move-to", "beds/herbs.md", window: { $0.window?.attachedSheet }, cleanup: {
                endSheet($0)
            }) { controller in
                await showListRow(controller, "beds/herbs.md")
                await waitUntil { controller.window?.attachedSheet == nil }
                controller.chooseFolder(moving: "beds/herbs.md")
                await waitUntil { controller.window?.attachedSheet != nil }
                await settleSheet(controller)
            },
        ]
        let account: [[Step]] = [
            docs("sign-in-code", window: { _ in workspace?.sheet?.window }) { controller in
                await showGit(.init(
                    status: gitStatus(ahead: 1), remote: docsRemote, problem: .needsCredential(host: "github.com")))
                workspace?.signInFlow = SnapshotGitHub.flow(.waits, interval: .seconds(5))
                workspace?.present(.signIn(host: "github.com"), on: controller.window)
                try? await Task.sleep(for: .milliseconds(500))
                await quiet(workspace?.sheet?.window)
            },
            docs("sign-in-token", window: { _ in workspace?.sheet?.window }) { controller in
                await showGit(.init(
                    status: gitStatus(ahead: 1), remote: docsOtherRemote,
                    problem: .needsCredential(host: "git.example.com")))
                workspace?.present(.token(host: "git.example.com"), on: controller.window)
                workspace?.sheet?.token?.username = "rowan"
                workspace?.sheet?.token?.token = String(repeating: "x", count: 28)
                try? await Task.sleep(for: .milliseconds(500))
                await quiet(workspace?.sheet?.window)
            },
            docs("sign-in-popover", window: { $0.syncPopover.window }, cleanup: { $0.syncPopover.close() }) { controller in
                workspace?.signInFlow = SnapshotGitHub.flow(.waits)
                await showGit(.init(
                    status: gitStatus(ahead: 1), remote: docsRemote, problem: .needsCredential(host: "github.com")))
                await showPopover(controller)
                controller.syncPopover.window?.makeFirstResponder(nil)
                try? await Task.sleep(for: .milliseconds(100))
            },
        ]
        let settings: [Step] = docsSettings("settings-general", .general)
            + docsSettings("settings-appearance", .appearance)
            + docsSettings("settings-editor", .editor)
            + docsSettings("settings-saving", .saving)
            + docs("settings-git", window: { _ in appDelegate?.settings?.window }) { _ in
                workspace?.preferences.commitName = "Rowan Gardener"
                workspace?.preferences.commitEmail = "rowan@example.com"
                await showGit(.init(status: gitStatus(), remote: docsRemote, account: .gitHub(login: "rowan-gardener")))
                await showSettings(.git, step: "docs-settings-git")
            }
        return (start + writing + links + saving + drawn + finding + moving + account).flatMap { $0 } + settings
    }

    // MARK: - Running

    private static var appDelegate: AppDelegate? { NSApp.delegate as? AppDelegate }
    private static var workspace: Workspace? { appDelegate?.workspace }

    /// The folder named by `ANCLA_SNAPSHOT`; an empty value counts as unset.
    static var directory: String? {
        guard let value = ProcessInfo.processInfo.environment["ANCLA_SNAPSHOT"], !value.isEmpty else { return nil }
        return value
    }

    static var isActive: Bool { directory != nil }

    /// Where Settings says the app is. Documentation steps set it to the usual place, so their pictures show the
    /// line a reader runs; other steps show where this bundle is.
    static var shownAppURL: URL?
    static var appURL: URL { shownAppURL ?? Bundle.main.bundleURL }

    /// Whether the run ends through the app's own quit, saving as the app does; set by the step `git-quit`.
    static var quitsLikeTheApp = false

    /// Turns off the animations of windows opening and closing, for this run only. Each one runs on a worker thread
    /// until the display has shown its frames; with the screen locked or asleep it never ends, and a run opens
    /// enough windows to hold every worker thread, which stalls the app when it quits.
    static func turnOffWindowAnimations() {
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["NSAutomaticWindowAnimationsEnabled"] = false
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    /// Where the images go.
    private static var output: URL?

    /// When the kernel started this process.
    private static var processStart: Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return nil }
        let time = info.kp_proc.p_un.__p_starttime
        return Date(timeIntervalSince1970: Double(time.tv_sec) + Double(time.tv_usec) / 1_000_000)
    }

    /// The words of `ANCLA_SNAPSHOT_ONLY`; every step runs when it is unset.
    private static var only: [String] {
        let value = ProcessInfo.processInfo.environment["ANCLA_SNAPSHOT_ONLY"] ?? ""
        return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// `directory` when it can be written; inside the sandbox, which cannot write there, the app's temporary
    /// folder.
    private static func outputDirectory(_ dir: String) -> URL? {
        let manager = FileManager.default
        let wanted = URL(fileURLWithPath: dir, isDirectory: true)
        if (try? manager.createDirectory(at: wanted, withIntermediateDirectories: true)) != nil,
           manager.isWritableFile(atPath: wanted.path)
        {
            return wanted
        }
        guard ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil else { return nil }
        // One folder per requested directory name, so runs for different topics never share one.
        let fallback = manager.temporaryDirectory.appendingPathComponent("ancla-snap", isDirectory: true)
            .appendingPathComponent(wanted.lastPathComponent, isDirectory: true)
        guard (try? manager.createDirectory(at: fallback, withIntermediateDirectories: true)) != nil else { return nil }
        print("snapshot: \(wanted.path) cannot be written from the sandbox; writing to \(fallback.path)")
        return fallback
    }

    static func runIfRequested() {
        guard let dir = directory else { return }
        guard let url = outputDirectory(dir) else {
            print("snapshot: cannot write to \(dir)")
            NSApp.terminate(nil)
            return
        }
        output = url
        if let started = processStart {
            print("snapshot: launched in \(Int((Date().timeIntervalSince(started) * 1000).rounded())) ms")
        }
        let fixtures = url.appendingPathComponent("fixtures", isDirectory: true)
        if let fonts = FontRegistry.registered {
            print("snapshot: \(fonts.count) fonts registered from \(fonts.folder.path)")
        } else {
            print("snapshot: no bundled fonts registered")
        }
        let language = Bundle.main.preferredLocalizations.first ?? "none"
        print("snapshot: localisation \(language), \"Open Folder…\" reads \"\(String(localized: "Open Folder…"))\"")
        Task { @MainActor in
            let started = ContinuousClock.now
            let only = only
            var number = 0
            for step in steps {
                if step.snaps { number += 1 }
                guard only.isEmpty || only.contains(where: { step.name.contains($0) }) else { continue }
                let name = step.snaps ? String(format: "%02d-%@", number, step.name) : step.name
                await reset()
                let controller = await prepare(step, in: fixtures.appendingPathComponent(name, isDirectory: true))
                switch step.folder {
                case .notes(let path), .docs(let path):
                    if controller == nil {
                        print("snapshot \(name): \(path) did not open")
                        continue
                    }
                case .none, .empty:
                    break
                }
                await step.setup(controller)
                if step.snaps {
                    let window = step.window?(controller)
                    if let window { place(window) }
                    try? await Task.sleep(for: .milliseconds(600))
                    snap(name, window: window, crop: step.crop?(controller))
                }
                await step.cleanup(controller)
            }
            await reset()
            try? FileManager.default.removeItem(at: fixtures)
            print("snapshot: windows on a screen of scale \(denseScreen?.backingScaleFactor ?? 1)")
            print("snapshot: done in \(ContinuousClock.now - started)")
            if !failedChecks.isEmpty {
                print("snapshot: \(failedChecks.count) checks FAILED: \(failedChecks.joined(separator: "; "))")
                exit(1)
            }
            NSApp.terminate(nil)
        }
    }

    /// Closes every window and puts the look back to Typewriter by day, at normal size, with no pinned panels.
    private static func reset() async {
        guard let workspace else { return }
        workspace.dismissSheet()
        workspace.signInFlow = nil
        shownAppURL = nil
        appDelegate?.discardSettings()
        for controller in workspace.windows.values {
            controller.quickOpen.close(restoringFocus: false)
            controller.editor.hideHoverLabel()
            controller.panels.maximumWindowWidth = nil
        }
        _ = workspace.closeAllNotes()
        workspace.allowsAutomaticSaving = quitsLikeTheApp
        workspace.welcomeWindow?.orderOut(nil)
        let preferences = workspace.preferences
        preferences.leftPanelPinned = false
        preferences.rightPanelPinned = false
        preferences.leftPanelOpen = true
        preferences.rightPanelOpen = true
        preferences.leftPanelWidth = PanelFit.defaultPanelWidth
        preferences.rightPanelWidth = PanelFit.defaultPanelWidth
        preferences.commitName = nil
        preferences.commitEmail = nil
        preferences.autoSave = true
        preferences.initialBranch = nil
        preferences.settingsPane = nil
        preferences.imageFolder = .namedAfterNote
        preferences.imageSubfolder = nil
        preferences.imageRepositoryFolder = nil
        preferences.noteListShowsAllFiles = false
        await look(theme: .typewriter, appearance: .day, scale: TextScale.standard)
    }

    /// Opens what `step` starts from, writing its folder under `directory`. Returns the note's window, alone on
    /// screen, its text styled and the caret at the end, where no markup shows.
    private static func prepare(_ step: Step, in directory: URL) async -> NoteWindowController? {
        guard let workspace else { return nil }
        switch step.folder {
        case .none:
            return nil
        case .empty:
            await open { try SnapshotFixtures.makeEmptyFolder(in: directory) }
            return nil
        case .notes(let path), .docs(let path):
            if case .docs = step.folder {
                await open { try SnapshotDocsFixture.makeFolder(in: directory) }
            } else {
                await open { try SnapshotFixtures.makeFolder(in: directory) }
            }
            if workspace.windows[path] == nil {
                for controller in Array(workspace.windows.values) { controller.window?.close() }
                workspace.openNote(path: path)
            }
            guard let controller = workspace.windows[path] else { return nil }
            if let window = controller.window { place(window) }
            await settle(controller.editor)
            if !step.atRest {
                caretAtEnd(controller.editor)
                await settle(controller.editor)
            }
            // Lets the restyled lines be laid out before steps read their positions.
            try? await Task.sleep(for: .milliseconds(300))
            return controller
        }
    }

    /// A screen of twice the density, when one is attached: there every layer, the hosted views' included, draws
    /// at the resolution the images are written at.
    private static var denseScreen: NSScreen? {
        NSScreen.screens.first { $0.backingScaleFactor >= 2 }
    }

    /// Centres a window about to show: on `denseScreen` in snapshot mode, so it never opens on another screen
    /// first; otherwise on the screen AppKit picks.
    static func center(_ window: NSWindow) {
        if isActive, denseScreen != nil { place(window) } else { window.center() }
    }

    /// Centres `window` on `denseScreen`, keeping its size.
    private static func place(_ window: NSWindow) {
        guard let screen = denseScreen, window.screen != screen || !window.isVisible else { return }
        let area = screen.visibleFrame
        let size = window.frame.size
        window.setFrameOrigin(NSPoint(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded()))
    }

    /// Writes a folder with `make`, opens it and waits for its index.
    private static func open(_ make: () throws -> URL) async {
        guard let workspace else { return }
        do {
            workspace.open(folder: try make())
        } catch {
            print("snapshot: cannot write the fixture: \(error.localizedDescription)")
            return
        }
        for _ in 0..<100 where workspace.index == nil || workspace.isIndexing {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// `rep` drawn over the ground sheets show in these pictures: white by day, dark grey by night.
    private static func onGround(_ rep: NSBitmapImageRep, dark: Bool) -> NSBitmapImageRep {
        guard let ground = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: rep.pixelsWide, pixelsHigh: rep.pixelsHigh, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0)?.retagging(with: .sRGB), let context = NSGraphicsContext(bitmapImageRep: ground)
        else { return rep }
        // The context draws in pixels; the picture keeps its size in points.
        let pixels = NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        (dark ? NSColor(srgbRed: 42 / 255, green: 42 / 255, blue: 42 / 255, alpha: 1) : NSColor.white).setFill()
        pixels.fill()
        rep.draw(in: pixels, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        ground.size = rep.size
        return ground
    }

    /// Writes a PNG of `window` (the key window, or the first visible one, when nil), title bar included, or of the
    /// part `crop` of it, in window coordinates, at twice its size in points whatever the screen, so weights and
    /// contrast read as on a high-density display.
    static func snap(_ name: String, window chosen: NSWindow?, crop: NSRect? = nil) {
        guard let output else { return }
        let window = chosen ?? NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil })
        // A popover's frame draws its glass as flat grey here: its content is drawn alone, on an opaque ground.
        let isPopover = window.map { String(describing: Swift.type(of: $0)).contains("Popover") } ?? false
        // A sheet's glass comes out transparent: it is drawn on the same opaque ground.
        let isSheet = window?.isSheet ?? false
        guard
            let window,
            let view = isPopover ? window.contentView : window.contentView?.superview ?? window.contentView
        else {
            print("snapshot \(name): no window")
            return
        }
        let area = crop.map { view.convert($0, from: nil).integral.intersection(view.bounds) } ?? view.bounds
        guard
            !area.isEmpty,
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(area.width * 2), pixelsHigh: Int(area.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                bytesPerRow: 0, bitsPerPixel: 0)?.retagging(with: .sRGB)
        else {
            print("snapshot \(name): nothing to photograph in \(crop.map { "\($0)" } ?? "the window")")
            return
        }
        rep.size = area.size
        // In sRGB, so the theme's colours keep their values. cacheDisplay leaves glass materials transparent;
        // enough to check layout and drawing.
        view.cacheDisplay(in: area, to: rep)
        let picture = isPopover || isSheet ? onGround(rep, dark: window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua) : rep
        let file = output.appendingPathComponent("\(name).png")
        guard let png = picture.representation(using: .png, properties: [:]) else {
            return print("snapshot \(name): no PNG")
        }
        do {
            try png.write(to: file)
            print("snapshot: \(file.path)")
        } catch {
            print("snapshot \(name): \(error.localizedDescription)")
        }
    }
}
#else
import AppKit

/// Release builds have no snapshot mode.
enum SnapshotMode {
    static let isActive = false

    @MainActor static func center(_ window: NSWindow) { window.center() }

    @MainActor static var appURL: URL { Bundle.main.bundleURL }
}
#endif
