import AppKit

@MainActor
enum MainMenu {
    static func build(target: AppDelegate) -> NSMenu {
        let main = NSMenu()

        let app = submenu(main, "Ancla")
        app.addItem(
            withTitle: String(localized: "About Ancla"),
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        item(app, String(localized: "Settings…"), #selector(AppDelegate.showSettings(_:)), ",", target)
        app.addItem(.separator())
        let services = NSMenu(title: String(localized: "Services"))
        app.addItem(withTitle: String(localized: "Services"), action: nil, keyEquivalent: "").submenu = services
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Hide Ancla"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let others = app.addItem(
            withTitle: String(localized: "Hide Others"),
            action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        others.keyEquivalentModifierMask = [.command, .option]
        app.addItem(
            withTitle: String(localized: "Show All"),
            action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: String(localized: "Quit Ancla"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let file = submenu(main, String(localized: "File"))
        item(file, String(localized: "New Note"), #selector(AppDelegate.newNote(_:)), "n", target)
        file.addItem(.separator())
        item(file, String(localized: "Open Folder…"), #selector(AppDelegate.openFolder(_:)), "o", target)
        item(file, String(localized: "Quick Open…"), #selector(AppDelegate.quickOpen(_:)), "p", target)
        file.addItem(.separator())
        item(file, String(localized: "Save"), #selector(AppDelegate.saveNote(_:)), "s", target)
        let sync = item(file, String(localized: "Sync Now"), #selector(AppDelegate.syncNow(_:)), "s", target)
        sync.keyEquivalentModifierMask = [.command, .control]
        file.addItem(.separator())
        file.addItem(withTitle: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let edit = submenu(main, String(localized: "Edit"))
        edit.addItem(withTitle: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let plain = edit.addItem(
            withTitle: String(localized: "Paste and Match Style"),
            action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "V")
        plain.keyEquivalentModifierMask = [.command, .option, .shift]
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(.separator())

        let find = NSMenu(title: String(localized: "Find"))
        edit.addItem(withTitle: String(localized: "Find"), action: nil, keyEquivalent: "").submenu = find
        findItem(find, String(localized: "Find…"), .showFindPanel, "f")
        let search = item(find, String(localized: "Search in Notes…"), #selector(AppDelegate.searchInNotes(_:)), "f", target)
        search.keyEquivalentModifierMask = [.command, .shift]
        findItem(find, String(localized: "Find Next"), .next, "g")
        findItem(find, String(localized: "Find Previous"), .previous, "G")
        findItem(find, String(localized: "Use Selection for Find"), .setFindString, "e")
        find.addItem(
            withTitle: String(localized: "Jump to Selection"),
            action: #selector(NSTextView.centerSelectionInVisibleArea(_:)), keyEquivalent: "j")

        let spelling = NSMenu(title: String(localized: "Spelling and Grammar"))
        edit.addItem(withTitle: String(localized: "Spelling and Grammar"), action: nil, keyEquivalent: "").submenu = spelling
        spelling.addItem(
            withTitle: String(localized: "Show Spelling and Grammar"),
            action: #selector(NSText.showGuessPanel(_:)), keyEquivalent: ":")
        spelling.addItem(
            withTitle: String(localized: "Check Document Now"),
            action: #selector(NSText.checkSpelling(_:)), keyEquivalent: ";")
        spelling.addItem(
            withTitle: String(localized: "Check Spelling While Typing"),
            action: #selector(NSTextView.toggleContinuousSpellChecking(_:)), keyEquivalent: "")

        buildFormat(submenu(main, String(localized: "Format")))

        let view = submenu(main, String(localized: "View"))
        item(view, String(localized: "Note List"), #selector(AppDelegate.toggleNoteList(_:)), "1", target)
        item(view, String(localized: "Backlinks"), #selector(AppDelegate.toggleBacklinks(_:)), "2", target)
        item(view, String(localized: "Tags"), #selector(AppDelegate.toggleTags(_:)), "3", target)
        view.addItem(.separator())
        item(view, String(localized: "Source Mode"), #selector(AppDelegate.toggleSourceMode(_:)), "'", target)
        view.addItem(.separator())
        item(view, String(localized: "Actual Size"), #selector(AppDelegate.actualSize(_:)), "0", target)
        item(view, String(localized: "Bigger"), #selector(AppDelegate.makeTextBigger(_:)), "+", target)
        // ⌘= reaches the same action without Shift on layouts where + needs it.
        let bigger = item(view, String(localized: "Bigger"), #selector(AppDelegate.makeTextBigger(_:)), "=", target)
        bigger.isHidden = true
        bigger.allowsKeyEquivalentWhenHidden = true
        item(view, String(localized: "Smaller"), #selector(AppDelegate.makeTextSmaller(_:)), "-", target)
        view.addItem(.separator())
        let fullScreen = view.addItem(
            withTitle: String(localized: "Enter Full Screen"),
            action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]

        let go = submenu(main, String(localized: "Go"))
        item(go, String(localized: "Back"), #selector(AppDelegate.goBack(_:)), "[", target)
        item(go, String(localized: "Forward"), #selector(AppDelegate.goForward(_:)), "]", target)

        let window = submenu(main, String(localized: "Window"))
        window.addItem(
            withTitle: String(localized: "Minimize"),
            action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        window.addItem(.separator())
        window.addItem(
            withTitle: String(localized: "Bring All to Front"),
            action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = window

        // macOS adds the search field to the help menu on its own.
        NSApp.helpMenu = submenu(main, String(localized: "Help"))

        return main
    }

    /// The markdown commands, sent to the text view that has the keyboard.
    private static func buildFormat(_ menu: NSMenu) {
        typealias Text = EditorTextView
        format(menu, String(localized: "Bold"), #selector(Text.formatBold(_:)), "b")
        format(menu, String(localized: "Italic"), #selector(Text.formatItalic(_:)), "i")
        format(menu, String(localized: "Strikethrough"), #selector(Text.formatStrikethrough(_:)), "x", [.command, .shift])
        format(menu, String(localized: "Inline Code"), #selector(Text.formatInlineCode(_:)), "c", [.command, .shift])
        format(menu, String(localized: "Link"), #selector(Text.formatLink(_:)), "k")
        menu.addItem(.separator())
        format(menu, String(localized: "Paragraph"), #selector(Text.formatHeading(_:)), "0", [.command, .option])
        for level in 1...6 {
            let title = String(format: String(localized: "Heading %lld"), level)
            let item = format(menu, title, #selector(Text.formatHeading(_:)), "\(level)", [.command, .option])
            item.tag = level
        }
        menu.addItem(.separator())
        format(menu, String(localized: "Numbered List"), #selector(Text.formatNumberedList(_:)), "7", [.command, .shift])
        format(menu, String(localized: "Bulleted List"), #selector(Text.formatBulletedList(_:)), "8", [.command, .shift])
        format(menu, String(localized: "Toggle Task"), #selector(Text.formatToggleTask(_:)), "\r")
        format(menu, String(localized: "Quote"), #selector(Text.formatQuote(_:)), "9", [.command, .shift])
        format(menu, String(localized: "Code Block"), #selector(Text.formatCodeBlock(_:)), "c", [.command, .option])
        menu.addItem(.separator())
        format(menu, String(localized: "Indent"), #selector(Text.formatIndent(_:)), "")
        format(menu, String(localized: "Outdent"), #selector(Text.formatOutdent(_:)), "")
        let up = String(Character(UnicodeScalar(NSUpArrowFunctionKey)!))
        let down = String(Character(UnicodeScalar(NSDownArrowFunctionKey)!))
        format(menu, String(localized: "Move Line Up"), #selector(Text.formatMoveLineUp(_:)), up, [.command, .option])
        format(menu, String(localized: "Move Line Down"), #selector(Text.formatMoveLineDown(_:)), down, [.command, .option])
    }

    @discardableResult
    private static func format(
        _ menu: NSMenu, _ title: String, _ action: Selector, _ key: String,
        _ modifiers: NSEvent.ModifierFlags = .command
    ) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func submenu(_ main: NSMenu, _ title: String) -> NSMenu {
        let menu = NSMenu(title: title)
        main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        return menu
    }

    @discardableResult
    private static func item(
        _ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ target: AnyObject
    ) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        item.target = target
        return item
    }

    /// An item of the find bar, which reads the action it runs from the item's tag.
    private static func findItem(_ menu: NSMenu, _ title: String, _ action: NSFindPanelAction, _ key: String) {
        let item = menu.addItem(
            withTitle: title, action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: key)
        item.tag = Int(action.rawValue)
    }
}
