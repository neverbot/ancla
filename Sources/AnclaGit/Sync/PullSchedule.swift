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

    public init() {}

    /// A pull finished, successful or not, so a failing remote is tried again only after a full interval.
    public mutating func pulled(at date: Date) {
        lastPull = date
        resignedActiveAt = nil
    }

    public mutating func resignedActive(at date: Date) {
        resignedActiveAt = date
    }

    /// When the interval since the last pull runs out; nil before the first pull, which is due at once.
    public func nextPullDate() -> Date? {
        lastPull?.addingTimeInterval(Self.interval)
    }

    /// True when a pull should start now: folder just opened (lastPull nil), interval elapsed while active, or the
    /// app came back after `awayThreshold`. Never while `hasUnwrittenEdits` (it waits for the next save) and never
    /// while another operation runs. A clock set back before the last pull counts as the interval elapsed.
    public func shouldPull(now: Date, isActive: Bool, becameActive: Bool, hasUnwrittenEdits: Bool, isBusy: Bool) -> Bool {
        guard !hasUnwrittenEdits, !isBusy else { return false }
        guard let lastPull else { return true }
        if becameActive, let resignedActiveAt, now.timeIntervalSince(resignedActiveAt) >= Self.awayThreshold {
            return true
        }
        guard isActive else { return false }
        let elapsed = now.timeIntervalSince(lastPull)
        return elapsed >= Self.interval || elapsed < 0
    }
}
