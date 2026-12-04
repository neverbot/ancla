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
    }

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

    /// The note list stays beside the page, in every window, instead of floating over it.
    public var leftPanelPinned: Bool {
        didSet { store(leftPanelPinned, for: Key.leftPanelPinned) }
    }

    /// The backlinks panel stays beside the page, in every window, instead of floating over it.
    public var rightPanelPinned: Bool {
        didSet { store(rightPanelPinned, for: Key.rightPanelPinned) }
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
    }

    private func store(_ value: Any?, for key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
