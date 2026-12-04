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
}
