import Foundation

/// When automatic saving acts on its own. Edited notes are written to their files `writeDelay` after typing stops.
/// The edits are committed and synced once typing has stopped for `idlePeriod`, or `ceiling` after the first edit not
/// yet committed while typing goes on; and when a window shows another note or closes, the folder changes and the app
/// quits. Holds no timer; the caller asks `dueDate()` and arms one.
public struct AutoSaveSchedule: Equatable, Sendable {
    /// How long after the last edit the edited notes are written.
    public static let defaultWriteDelay: Duration = .seconds(2)
    /// The pauses in typing after which the edits are committed, offered in Settings.
    public static let idlePeriods: [Duration] = [.seconds(300), .seconds(600), .seconds(1200), .seconds(1800)]
    public static let defaultIdlePeriod: Duration = .seconds(600)
    /// The longest edits wait to be committed while typing goes on, from the first edit not yet committed.
    public static let defaultCeiling: Duration = .seconds(1800)
    /// How long a write or a commit that fell due while another program held the repository waits before it is
    /// tried again.
    public static let heldRetry: Duration = .seconds(30)

    public var isEnabled: Bool
    public var idlePeriod: Duration
    public var writeDelay: Duration
    public var ceiling: Duration
    /// When the latest edit not yet written was made.
    public private(set) var lastEdit: Date?
    /// When the latest edit not yet committed was made.
    public private(set) var lastUncommittedEdit: Date?
    /// When the first edit not yet committed was made; the ceiling runs from it.
    public private(set) var firstUncommittedEdit: Date?
    /// Counts edits; a write or a commit records the value it saw, so an edit made while it ran stays due whatever
    /// the clock says.
    public private(set) var generation = 0
    /// Nothing is due before this moment: another program held the repository when something fell due.
    public private(set) var heldUntil: Date?

    public init(
        isEnabled: Bool = true, idlePeriod: Duration = AutoSaveSchedule.defaultIdlePeriod,
        writeDelay: Duration = AutoSaveSchedule.defaultWriteDelay, ceiling: Duration = AutoSaveSchedule.defaultCeiling
    ) {
        self.isEnabled = isEnabled
        self.idlePeriod = idlePeriod
        self.writeDelay = writeDelay
        self.ceiling = ceiling
    }

    /// The pauses run from `date`, even when the clock was set back since the previous edit.
    public mutating func edited(at date: Date) {
        generation &+= 1
        lastEdit = date
        lastUncommittedEdit = date
        if firstUncommittedEdit == nil { firstUncommittedEdit = date }
    }

    /// A write captured the text when `generation` had this value; an edit made after it stays due.
    public mutating func written(upTo generation: Int) {
        if generation == self.generation { lastEdit = nil }
    }

    /// A commit was asked for once every note was written at `generation`. An edit made after it stays due, and the
    /// ceiling runs from the latest edit, which came after the commit began.
    public mutating func committed(upTo generation: Int) {
        written(upTo: generation)
        heldUntil = nil
        if generation == self.generation {
            lastUncommittedEdit = nil
            firstUncommittedEdit = nil
        } else {
            firstUncommittedEdit = lastUncommittedEdit
        }
    }

    /// Edits made in the app wait to be committed.
    public var hasUncommittedEdits: Bool { lastUncommittedEdit != nil }

    /// When the edited notes are due to be written; nil when off or nothing waits.
    public func writeDueDate() -> Date? {
        guard isEnabled, let lastEdit else { return nil }
        return held(lastEdit.addingTimeInterval(Self.seconds(writeDelay)))
    }

    /// When the edits are due to be committed; nil when off or nothing waits.
    public func commitDueDate() -> Date? {
        guard isEnabled, let lastUncommittedEdit else { return nil }
        let idle = lastUncommittedEdit.addingTimeInterval(Self.seconds(idlePeriod))
        let longest = (firstUncommittedEdit ?? lastUncommittedEdit).addingTimeInterval(Self.seconds(ceiling))
        return held(min(idle, longest))
    }

    /// The next moment anything is due; nil when off or nothing waits.
    public func dueDate() -> Date? {
        switch (writeDueDate(), commitDueDate()) {
        case let (write?, commit?): min(write, commit)
        case let (write?, nil): write
        case let (nil, commit?): commit
        case (nil, nil): nil
        }
    }

    /// Whether the edited notes should be written now. Never while an operation started outside the app (a rebase, a
    /// cherry-pick…) holds the repository.
    public func isWriteDue(now: Date, repositoryBusy: Bool = false) -> Bool {
        guard !repositoryBusy, let due = writeDueDate() else { return false }
        return now >= due
    }

    /// Whether the edits should be written and committed now. Never while an operation started outside the app holds
    /// the repository.
    public func isCommitDue(now: Date, repositoryBusy: Bool = false) -> Bool {
        guard !repositoryBusy, let due = commitDueDate() else { return false }
        return now >= due
    }

    /// Something fell due while another program held the repository: nothing is due again before `heldRetry`.
    public mutating func repositoryHeld(at date: Date) {
        heldUntil = date.addingTimeInterval(Self.seconds(Self.heldRetry))
    }

    private func held(_ date: Date) -> Date {
        guard let heldUntil else { return date }
        return max(date, heldUntil)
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

    /// Whether showing another note, closing a window, opening another folder and quitting commit and sync too,
    /// beyond writing the note.
    public var savesOnClose: Bool { isEnabled }

    static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
