import Foundation

/// When saving runs on its own: once the note has been quiet for `quietPeriod` after the last edit, and when a
/// window closes or the app quits. Holds no timer; the caller asks `dueDate()` and arms one.
public struct AutoSaveSchedule: Equatable, Sendable {
    /// The quiet periods offered in Settings.
    public static let quietPeriods: [Duration] = [.seconds(30), .seconds(60), .seconds(120), .seconds(300)]
    public static let defaultQuietPeriod: Duration = .seconds(60)

    public var isEnabled: Bool
    public var quietPeriod: Duration
    /// The latest edit not yet saved.
    public private(set) var lastEdit: Date?

    public init(isEnabled: Bool = true, quietPeriod: Duration = AutoSaveSchedule.defaultQuietPeriod) {
        self.isEnabled = isEnabled
        self.quietPeriod = quietPeriod
    }

    public mutating func edited(at date: Date) {
        if let lastEdit, lastEdit > date { return }
        lastEdit = date
    }

    /// Every edit is saved.
    public mutating func saved() {
        lastEdit = nil
    }

    /// A save captured the text as it was at `date`; an edit made after it stays due.
    public mutating func saved(editsUpTo date: Date) {
        if let lastEdit, lastEdit <= date { self.lastEdit = nil }
    }

    /// When the next automatic save is due; nil when off or nothing is waiting.
    public func dueDate() -> Date? {
        guard isEnabled, let lastEdit else { return nil }
        return lastEdit.addingTimeInterval(Self.seconds(quietPeriod))
    }

    public func isDue(now: Date) -> Bool {
        guard let due = dueDate() else { return false }
        return now >= due
    }

    /// Whether closing a window and quitting save too, beyond writing the file.
    public var savesOnClose: Bool { isEnabled }

    static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
