import Foundation

/// When the remote's changes are brought in without being asked: when the folder opens, every `interval` while the
/// app is active, and when the app becomes active again after `awayThreshold` away. Pushing pulls first on its own
/// and is not scheduled here. Holds no timer; the caller asks `shouldPull` on each tick and on each activation.
public struct PullSchedule: Equatable, Sendable {
    public static let interval: TimeInterval = 300
    public static let awayThreshold: TimeInterval = 60

    /// When the last pull finished, whether it worked or not; nil until the first one.
    public private(set) var lastPull: Date?
    /// When the app last stopped being active, if no pull has run since.
    public private(set) var resignedActiveAt: Date?
    /// A pull came due while something held it back; it runs as soon as nothing does, while the app is active.
    public private(set) var pullDeferred = false

    public init() {}

    /// A pull finished, successful or not, so a failing remote is tried again only after a full interval.
    public mutating func pulled(at date: Date) {
        lastPull = date
        resignedActiveAt = nil
        pullDeferred = false
    }

    public mutating func resignedActive(at date: Date) {
        resignedActiveAt = date
    }

    /// When the interval since the last pull runs out; nil before the first pull, which is due at once.
    public func nextPullDate() -> Date? {
        lastPull?.addingTimeInterval(Self.interval)
    }

    /// True when a pull should start now: folder just opened (lastPull nil), interval elapsed while active, the app
    /// came back after `awayThreshold`, or a pull held back earlier is still owed while active. Never while
    /// `hasUnwrittenEdits` (it waits for the next save), while another operation runs, while a merge waits for its
    /// conflicts or while an operation started outside the app holds the repository; a pull due then is remembered
    /// in `pullDeferred`. A clock set back before the last pull counts as the interval elapsed.
    public mutating func shouldPull(
        now: Date, isActive: Bool, becameActive: Bool, hasUnwrittenEdits: Bool, isBusy: Bool, isMerging: Bool,
        isRepositoryBusy: Bool
    ) -> Bool {
        guard isDue(now: now, isActive: isActive, becameActive: becameActive) else { return false }
        if hasUnwrittenEdits || isBusy || isMerging || isRepositoryBusy {
            pullDeferred = true
            return false
        }
        return true
    }

    private func isDue(now: Date, isActive: Bool, becameActive: Bool) -> Bool {
        guard let lastPull else { return true }
        if becameActive, let resignedActiveAt, now.timeIntervalSince(resignedActiveAt) >= Self.awayThreshold {
            return true
        }
        guard isActive else { return false }
        if pullDeferred { return true }
        let elapsed = now.timeIntervalSince(lastPull)
        return elapsed >= Self.interval || elapsed < 0
    }
}
