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

    @Test func remembersKeptImagesPerFolder() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.setKeptImages(["beans/pod.png", "beans/leaf.png"], in: "/garden")
        first.setKeptImages(["peas/pod.png"], in: "/orchard")
        let second = Preferences(defaults: store)
        let garden = second.keptImages(in: "/garden")
        #expect(garden == ["beans/leaf.png", "beans/pod.png"])
        second.setKeptImages([], in: "/orchard")
        let orchard = Preferences(defaults: store).keptImages(in: "/orchard")
        #expect(orchard.isEmpty)
        let gardenAgain = Preferences(defaults: store).keptImages(in: "/garden")
        #expect(gardenAgain.count == 2)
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

    @Test func pinnedPanelsStartOpen() {
        let preferences = Preferences(defaults: defaults())
        #expect(preferences.leftPanelOpen)
        #expect(preferences.rightPanelOpen)
        #expect(!preferences.leftPanelOpensOpen)
        preferences.leftPanelPinned = true
        #expect(preferences.leftPanelOpensOpen)
        #expect(!preferences.rightPanelOpensOpen)
    }

    @Test func remembersClosedPanels() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.leftPanelPinned = true
        first.rightPanelPinned = true
        first.leftPanelOpen = false
        let second = Preferences(defaults: store)
        #expect(!second.leftPanelOpen)
        #expect(second.rightPanelOpen)
        #expect(!second.leftPanelOpensOpen)
        #expect(second.rightPanelOpensOpen)
        second.leftPanelOpen = true
        second.rightPanelOpen = false
        let third = Preferences(defaults: store)
        #expect(third.leftPanelOpensOpen)
        #expect(!third.rightPanelOpensOpen)
    }

    @Test func floatingPanelsLeftOpenStartClosed() {
        let preferences = Preferences(defaults: defaults())
        preferences.leftPanelOpen = true
        preferences.rightPanelOpen = true
        #expect(!preferences.leftPanelOpensOpen)
        #expect(!preferences.rightPanelOpensOpen)
    }

    @Test func savingDefaults() {
        let preferences = Preferences(defaults: defaults())
        #expect(preferences.autoSave)
        #expect(preferences.historyIdleMinutes == 10)
        #expect(preferences.commitName == nil)
        #expect(preferences.commitEmail == nil)
    }

    @Test func remembersSavingAndIdentity() {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.autoSave = false
        first.historyIdleMinutes = 20
        first.commitName = "Test Writer"
        first.commitEmail = "writer@example.invalid"
        let second = Preferences(defaults: store)
        #expect(!second.autoSave)
        #expect(second.historyIdleMinutes == 20)
        #expect(second.commitName == "Test Writer")
        #expect(second.commitEmail == "writer@example.invalid")
        second.commitName = nil
        let third = Preferences(defaults: store)
        #expect(third.commitName == nil)
    }

    @Test func noteListShowsAllFilesOffByDefaultAndPersists() {
        let store = defaults()
        let first = Preferences(defaults: store)
        #expect(!first.noteListShowsAllFiles)
        first.noteListShowsAllFiles = true
        let second = Preferences(defaults: store)
        #expect(second.noteListShowsAllFiles)
    }

    @Test(arguments: [(1, 5), (5, 5), (7, 5), (8, 10), (12, 10), (15, 20), (25, 30), (600, 30)])
    func pauseBeforeRecordingIsOneOfTheChoices(asked: Int, kept: Int) {
        let store = defaults()
        let first = Preferences(defaults: store)
        first.historyIdleMinutes = asked
        #expect(first.historyIdleMinutes == kept)
        store.set(asked, forKey: "historyIdleMinutes")
        let second = Preferences(defaults: store)
        #expect(second.historyIdleMinutes == kept)
    }

    @Test func pauseBeforeRecordingChoices() {
        #expect(Preferences.historyIdleChoices == [5, 10, 20, 30])
    }

    @Test func theEarlierQuietPeriodIsDropped() {
        let store = defaults()
        store.set(30, forKey: "autoSaveQuietSeconds")
        let preferences = Preferences(defaults: store)
        #expect(preferences.historyIdleMinutes == 10)
        let left = store.object(forKey: "autoSaveQuietSeconds")
        #expect(left == nil)
    }

    @Test func panelWidthsDefaultAndPersist() {
        let store = defaults()
        let first = Preferences(defaults: store)
        #expect(first.leftPanelWidth == 280)
        #expect(first.rightPanelWidth == 280)
        first.leftPanelWidth = 350
        first.rightPanelWidth = 230
        let second = Preferences(defaults: store)
        #expect(second.leftPanelWidth == 350)
        #expect(second.rightPanelWidth == 230)
    }

    @Test func panelWidthsAreClamped() {
        let store = defaults()
        store.set(5000.0, forKey: "leftPanelWidth")
        let preferences = Preferences(defaults: store)
        #expect(preferences.leftPanelWidth == 480)
        preferences.rightPanelWidth = 10
        #expect(preferences.rightPanelWidth == 200)
        let reread = Preferences(defaults: store)
        #expect(reread.rightPanelWidth == 200)
    }

    @Test func remembersWhereImagesGo() {
        let store = defaults()
        let first = Preferences(defaults: store)
        #expect(first.imagePlacement == ImagePlacement())
        first.imageFolder = .subfolder
        first.imageSubfolder = "media"
        first.imageRepositoryFolder = "static"
        let second = Preferences(defaults: store)
        #expect(second.imagePlacement == ImagePlacement(choice: .subfolder, subfolder: "media", repositoryFolder: "static"))
        store.set("elsewhere", forKey: "imageFolder")
        let third = Preferences(defaults: store)
        #expect(third.imageFolder == .namedAfterNote)
    }
}
