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
        static let commitName = "commitName"
        static let commitEmail = "commitEmail"
        static let initialBranch = "initialBranch"
        static let autoSave = "autoSave"
        static let autoSaveQuietSeconds = "autoSaveQuietSeconds"
    }

    /// The pauses after the last edit that automatic saving waits for, in seconds.
    public static let autoSaveQuietChoices = [30, 60, 120, 300]
    public static let defaultAutoSaveQuietSeconds = 60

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

    /// Notes are saved, committed and synced on their own after a pause in typing, on close and on quit.
    public var autoSave: Bool {
        didSet { store(autoSave, for: Key.autoSave) }
    }

    /// The pause automatic saving waits for, always one of `autoSaveQuietChoices`.
    public var autoSaveQuietSeconds: Int {
        get { quietSeconds }
        set {
            quietSeconds = Self.nearestQuietChoice(newValue)
            store(quietSeconds, for: Key.autoSaveQuietSeconds)
        }
    }

    private var quietSeconds: Int

    /// The choice closest to `seconds`; the longer one when two are as close.
    static func nearestQuietChoice(_ seconds: Int) -> Int {
        autoSaveQuietChoices.min { first, second in
            let a = abs(first - seconds), b = abs(second - seconds)
            return a == b ? first > second : a < b
        } ?? defaultAutoSaveQuietSeconds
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
        commitName = defaults.string(forKey: Key.commitName)
        commitEmail = defaults.string(forKey: Key.commitEmail)
        initialBranch = defaults.string(forKey: Key.initialBranch)
        autoSave = defaults.object(forKey: Key.autoSave) as? Bool ?? true
        let storedQuiet = defaults.object(forKey: Key.autoSaveQuietSeconds) as? Int
        quietSeconds = Self.nearestQuietChoice(storedQuiet ?? Self.defaultAutoSaveQuietSeconds)
    }

    private func store(_ value: Any?, for key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
