import AnclaEditor
import Foundation
import Testing

@Suite @MainActor struct PreferencesTests {
    func defaults() -> UserDefaults {
        let name = "ancla-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    @Test func remembersFolderAndNote() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.folderBookmark = Data([1, 2, 3])
        first.lastNotePath = "guides/setup.md"
        let second = Preferences(defaults: store)
        #expect(second.folderBookmark == Data([1, 2, 3]))
        #expect(second.lastNotePath == "guides/setup.md")
    }

    @Test func startsEmpty() {
        let preferences = Preferences(defaults: defaults())
        #expect(preferences.folderBookmark == nil)
        #expect(preferences.lastNotePath == nil)
    }

    @Test func forgetsClearedValues() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.folderBookmark = Data([1])
        first.lastNotePath = "a.md"
        first.folderBookmark = nil
        first.lastNotePath = nil
        let second = Preferences(defaults: store)
        #expect(second.folderBookmark == nil)
        #expect(second.lastNotePath == nil)
    }

    @Test func appearanceDefaults() {
        let preferences = Preferences(defaults: defaults())
        #expect(preferences.theme == .typewriter)
        #expect(preferences.appearance == .system)
        #expect(preferences.textScale == 1.0)
    }

    @Test func remembersAppearance() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.theme = .book
        first.appearance = .night
        first.textScale = 1.3
        let second = Preferences(defaults: store)
        #expect(second.theme == .book)
        #expect(second.appearance == .night)
        #expect(second.textScale == 1.3)
    }

    @Test func unknownStoredValuesFallBack() {
        let store = defaults()
        store.set("parchment", forKey: "theme")
        store.set("dusk", forKey: "appearance")
        let preferences = Preferences(defaults: store)
        #expect(preferences.theme == .typewriter)
        #expect(preferences.appearance == .system)
    }

    @Test func storedScaleIsClamped() {
        let store = defaults()
        store.set(5.0, forKey: "textScale")
        let preferences = Preferences(defaults: store)
        #expect(preferences.textScale == 2.0)
    }

    @Test func writtenScaleIsClamped() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.textScale = 0.2
        #expect(first.textScale == 0.8)
        let second = Preferences(defaults: store)
        #expect(second.textScale == 0.8)
    }

    @Test func panelsStartFloating() {
        let preferences = Preferences(defaults: defaults())
        #expect(!preferences.leftPanelPinned)
        #expect(!preferences.rightPanelPinned)
    }

    @Test func remembersPinnedPanels() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.leftPanelPinned = true
        let second = Preferences(defaults: store)
        #expect(second.leftPanelPinned)
        #expect(!second.rightPanelPinned)
        second.leftPanelPinned = false
        second.rightPanelPinned = true
        let third = Preferences(defaults: store)
        #expect(!third.leftPanelPinned)
        #expect(third.rightPanelPinned)
    }
}
