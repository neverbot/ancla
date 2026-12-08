import Foundation

/// When saving runs on its own: once the note has been quiet for `quietPeriod` after the last edit, and when a
/// window closes or the app quits. Holds no timer; the caller asks `dueDate()` and arms one.
public struct AutoSaveSchedule: Equatable, Sendable {
    /// The quiet periods offered in Settings.
    public static let quietPeriods: [Duration] = [.seconds(30), .seconds(60), .seconds(120), .seconds(300)]
    public static let defaultQuietPeriod: Duration = .seconds(60)

    public var isEnabled: Bool
    public var quietPeriod: Duration
    /// When the latest edit not yet saved was made.
    public private(set) var lastEdit: Date?
    /// Counts edits; a save records the value it saw, so an edit made while it ran stays due whatever the clock says.
    public private(set) var generation = 0

    public init(isEnabled: Bool = true, quietPeriod: Duration = AutoSaveSchedule.defaultQuietPeriod) {
        self.isEnabled = isEnabled
        self.quietPeriod = quietPeriod
    }

    /// The quiet period runs from `date`, even when the clock was set back since the previous edit.
    public mutating func edited(at date: Date) {
        generation &+= 1
        lastEdit = date
    }

    /// Every edit is saved.
    public mutating func saved() {
        lastEdit = nil
    }

    /// A save captured the text when `generation` had this value; an edit made after it stays due.
    public mutating func saved(upTo generation: Int) {
        if generation == self.generation { lastEdit = nil }
    }

    /// When the next automatic save is due; nil when off or nothing is waiting.
    public func dueDate() -> Date? {
        guard isEnabled, let lastEdit else { return nil }
        return lastEdit.addingTimeInterval(Self.seconds(quietPeriod))
    }

    /// Whether an automatic save should start now. Never while an operation started outside the app (a rebase, a
    /// cherry-pick…) holds the repository.
    public func isDue(now: Date, repositoryBusy: Bool = false) -> Bool {
        guard !repositoryBusy, let due = dueDate() else { return false }
        return now >= due
    }

    /// A save stopped for want of a name and an email address: automatic saves commit nothing more until one is
    /// known (`commitsWait`).
    public private(set) var waitsForIdentity = false

    /// A save stopped because nothing gave a name and an email address to sign the commit with.
    public mutating func identityMissing() {
        waitsForIdentity = true
    }

    /// A save committed, or a name and an email address became known: automatic saves commit again.
    public mutating func identityFound() {
        waitsForIdentity = false
    }

    /// Whether an automatic save must skip committing: an earlier save stopped for want of an identity and
    /// `hasIdentity` says there is still none. The notes are written either way.
    public func commitsWait(hasIdentity: Bool) -> Bool {
        waitsForIdentity && !hasIdentity
    }

    /// Whether closing a window and quitting save too, beyond writing the file.
    public var savesOnClose: Bool { isEnabled }

    static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
