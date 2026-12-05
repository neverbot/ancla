import Foundation

/// Held while files in a repository's working folder are checked and written. The library takes it around every
/// update of the folder (bringing in the remote's changes, recovering an interrupted update, keeping a side of a
/// conflict, undoing a merge); anything else that writes notes into the folder takes it too, so the two never
/// interleave. A thread that holds it can take it again.
public final class FolderLock: @unchecked Sendable {
    private let lock = NSRecursiveLock()

    public init() {}

    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }
}
