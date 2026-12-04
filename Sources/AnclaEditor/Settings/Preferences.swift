import Foundation
import Observation

/// Settings and remembered state, kept in `UserDefaults`. Each property is read once when created and written back
/// on every change.
@Observable @MainActor
public final class Preferences {
    private enum Key {
        static let folderBookmark = "folderBookmark"
        static let lastNotePath = "lastNotePath"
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

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folderBookmark = defaults.data(forKey: Key.folderBookmark)
        lastNotePath = defaults.string(forKey: Key.lastNotePath)
    }

    private func store(_ value: Any?, for key: String) {
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}
