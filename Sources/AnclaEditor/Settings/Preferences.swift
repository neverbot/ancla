import Foundation
import Observation

/// Whether notes show by day or by night: following the system, or fixed.
public enum Appearance: String, CaseIterable, Sendable {
    case system, day, night
}

/// Settings and remembered state, kept in `UserDefaults`. Each property is read once when created and written back
/// on every change.
@Observable @MainActor
public final class Preferences {
    private enum Key {
        static let folderBookmark = "folderBookmark"
        static let lastNotePath = "lastNotePath"
        static let theme = "theme"
        static let appearance = "appearance"
        static let textScale = "textScale"
        static let leftPanelPinned = "leftPanelPinned"
        static let rightPanelPinned = "rightPanelPinned"
        static let leftPanelOpen = "leftPanelOpen"
        static let rightPanelOpen = "rightPanelOpen"
        static let leftPanelWidth = "leftPanelWidth"
        static let rightPanelWidth = "rightPanelWidth"
        static let commitName = "commitName"
        static let commitEmail = "commitEmail"
        static let initialBranch = "initialBranch"
        static let autoSave = "autoSave"
        static let historyIdleMinutes = "historyIdleMinutes"
        static let settingsPane = "settingsPane"
        static let imageFolder = "imageFolder"
        static let imageSubfolder = "imageSubfolder"
        static let imageRepositoryFolder = "imageRepositoryFolder"
        static let noteListShowsAllFiles = "noteListShowsAllFiles"
        static let keptImages = "keptUnusedImages"
        /// Held the pause before an automatic save of an earlier version; removed when read.
        static let retiredQuietSeconds = "autoSaveQuietSeconds"
    }

    /// The pauses in typing, in minutes, after which automatic saving records the edits in the history.
    public static let historyIdleChoices = [5, 10, 20, 30]
    public static let defaultHistoryIdleMinutes = 10

    @ObservationIgnored private let defaults: UserDefaults

    /// Security-scoped bookmark of the open folder.
    public var folderBookmark: Data? {
        didSet { store(folderBookmark, for: Key.folderBookmark) }
    }

    /// Repository-relative path of the note shown last.
    public var lastNotePath: String? {
        didSet { store(lastNotePath, for: Key.lastNotePath) }
    }

    public var theme: ThemeName {
        didSet { store(theme.rawValue, for: Key.theme) }
    }

    public var appearance: Appearance {
        didSet { store(appearance.rawValue, for: Key.appearance) }
    }

    /// Multiplier applied to every text size, always inside `TextScale.range` and rounded to one decimal.
    public var textScale: Double {
        get { clampedTextScale }
        set {
            clampedTextScale = TextScale.clamped(newValue)
            store(clampedTextScale, for: Key.textScale)
        }
    }

    private var clampedTextScale: Double

    /// The note list sits beside the page in every window and stays open while typing.
    public var leftPanelPinned: Bool {
        didSet { store(leftPanelPinned, for: Key.leftPanelPinned) }
    }

    /// The backlinks panel sits beside the page in every window and stays open while typing.
    public var rightPanelPinned: Bool {
        didSet { store(rightPanelPinned, for: Key.rightPanelPinned) }
    }

    /// The note list was left open, the last time it was opened or closed in any window.
    public var leftPanelOpen: Bool {
        didSet { store(leftPanelOpen, for: Key.leftPanelOpen) }
    }

    /// The backlinks panel was left open, the last time it was opened or closed in any window.
    public var rightPanelOpen: Bool {
        didSet { store(rightPanelOpen, for: Key.rightPanelOpen) }
    }

    /// A new window opens with the note list open: it is pinned and was left open. A floating panel starts closed,
    /// so it never covers the page of a window just opened.
    public var leftPanelOpensOpen: Bool { leftPanelPinned && leftPanelOpen }

    /// A new window opens with the backlinks open: they are pinned and were left open.
    public var rightPanelOpensOpen: Bool { rightPanelPinned && rightPanelOpen }

    /// The width of the note list, in points, always inside the range `PanelFit` allows.
    public var leftPanelWidth: Double {
        get { leftWidth }
        set {
            leftWidth = PanelFit.clampedWidth(newValue)
            store(leftWidth, for: Key.leftPanelWidth)
        }
    }

    /// The width of the backlinks panel, in points, always inside the range `PanelFit` allows.
    public var rightPanelWidth: Double {
        get { rightWidth }
        set {
            rightWidth = PanelFit.clampedWidth(newValue)
            store(rightWidth, for: Key.rightPanelWidth)
        }
    }

    private var leftWidth: Double
    private var rightWidth: Double

    /// The name commits are signed with when the repository has none of its own.
    public var commitName: String? {
        didSet { store(commitName, for: Key.commitName) }
    }

    /// The email address commits are signed with when the repository has none of its own.
    public var commitEmail: String? {
        didSet { store(commitEmail, for: Key.commitEmail) }
    }

    /// The branch a history started in the app begins on, as typed; nil for the default.
    public var initialBranch: String? {
        didSet { store(initialBranch, for: Key.initialBranch) }
    }

    /// Notes are written on their own as typing stops, and committed and synced after a longer pause, on leaving a
    /// note and on quit.
    public var autoSave: Bool {
        didSet { store(autoSave, for: Key.autoSave) }
    }

    /// The pause in typing, in minutes, after which automatic saving commits and syncs; always one of
    /// `historyIdleChoices`.
    public var historyIdleMinutes: Int {
        get { idleMinutes }
        set {
            idleMinutes = Self.nearestIdleChoice(newValue)
            store(idleMinutes, for: Key.historyIdleMinutes)
        }
    }

    private var idleMinutes: Int

    /// The pane the Settings window showed last, by name; nil for the first.
    public var settingsPane: String? {
        didSet { store(settingsPane, for: Key.settingsPane) }
    }

    /// Where images added to a note are written.
    public var imageFolder: ImageFolderChoice {
        didSet { store(imageFolder.rawValue, for: Key.imageFolder) }
    }

    /// The subfolder next to the note images go to, as typed; nil for the default.
    public var imageSubfolder: String? {
        didSet { store(imageSubfolder, for: Key.imageSubfolder) }
    }

    /// The repository folder images go to, as typed; nil for the default.
    public var imageRepositoryFolder: String? {
        didSet { store(imageRepositoryFolder, for: Key.imageRepositoryFolder) }
    }

    /// The note list shows every folder and file of the folder, beside the notes and the folders holding them.
    public var noteListShowsAllFiles: Bool {
        didSet { store(noteListShowsAllFiles, for: Key.noteListShowsAllFiles) }
    }

    /// The three image settings together.
    public var imagePlacement: ImagePlacement {
        ImagePlacement(choice: imageFolder, subfolder: imageSubfolder, repositoryFolder: imageRepositoryFolder)
    }

    /// The choice closest to `minutes`; the longer one when two are as close.
    static func nearestIdleChoice(_ minutes: Int) -> Int {
        historyIdleChoices.min { first, second in
            let a = abs(first - minutes), b = abs(second - minutes)
            return a == b ? first > second : a < b
        } ?? defaultHistoryIdleMinutes
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folderBookmark = defaults.data(forKey: Key.folderBookmark)
        lastNotePath = defaults.string(forKey: Key.lastNotePath)
        theme = defaults.string(forKey: Key.theme).flatMap(ThemeName.init(rawValue:)) ?? .typewriter
        appearance = defaults.string(forKey: Key.appearance).flatMap(Appearance.init(rawValue:)) ?? .system
        let storedScale = defaults.object(forKey: Key.textScale) as? Double
        clampedTextScale = TextScale.clamped(storedScale ?? TextScale.standard)
        leftPanelPinned = defaults.bool(forKey: Key.leftPanelPinned)
        rightPanelPinned = defaults.bool(forKey: Key.rightPanelPinned)
        leftPanelOpen = defaults.object(forKey: Key.leftPanelOpen) as? Bool ?? true
        rightPanelOpen = defaults.object(forKey: Key.rightPanelOpen) as? Bool ?? true
        leftWidth = PanelFit.clampedWidth(
            defaults.object(forKey: Key.leftPanelWidth) as? Double ?? PanelFit.defaultPanelWidth)
        rightWidth = PanelFit.clampedWidth(
            defaults.object(forKey: Key.rightPanelWidth) as? Double ?? PanelFit.defaultPanelWidth)
        commitName = defaults.string(forKey: Key.commitName)
        commitEmail = defaults.string(forKey: Key.commitEmail)
        initialBranch = defaults.string(forKey: Key.initialBranch)
        autoSave = defaults.object(forKey: Key.autoSave) as? Bool ?? true
        let storedIdle = defaults.object(forKey: Key.historyIdleMinutes) as? Int
        idleMinutes = Self.nearestIdleChoice(storedIdle ?? Self.defaultHistoryIdleMinutes)
        settingsPane = defaults.string(forKey: Key.settingsPane)
        imageFolder = defaults.string(forKey: Key.imageFolder).flatMap(ImageFolderChoice.init(rawValue:))
            ?? .namedAfterNote
        imageSubfolder = defaults.string(forKey: Key.imageSubfolder)
        imageRepositoryFolder = defaults.string(forKey: Key.imageRepositoryFolder)
        noteListShowsAllFiles = defaults.bool(forKey: Key.noteListShowsAllFiles)
        defaults.removeObject(forKey: Key.retiredQuietSeconds)
    }

    /// The images of the folder at `folder` (a standardized path) the user chose to keep when offered as unused,
    /// as repository-relative paths.
    public func keptImages(in folder: String) -> Set<String> {
        let stored = defaults.dictionary(forKey: Key.keptImages)?[folder] as? [String] ?? []
        return Set(stored)
    }

    /// Remembers `paths` as the kept images of the folder at `folder`; none forgets the folder.
    public func setKeptImages(_ paths: Set<String>, in folder: String) {
        var all = defaults.dictionary(forKey: Key.keptImages) ?? [:]
        all[folder] = paths.isEmpty ? nil : paths.sorted()
        store(all.isEmpty ? nil : all, for: Key.keptImages)
    }

    private func store(_ value: Any?, for key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
