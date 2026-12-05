import Foundation

/// Held while files in a repository's working folder are checked and written. The library takes it around every
/// update of the folder (bringing in the remote's changes, recovering an interrupted update, keeping a side of a
/// conflict, undoing a merge); anything else that writes notes into the folder takes it too, so the two never
/// interleave. A thread that holds it can take it again.
///
/// The main thread takes it to write notes, so whoever holds it must never wait for the main thread or the main
/// actor (no `DispatchQueue.main.sync`, no awaiting main-actor work): that would deadlock.
public final class FolderLock: @unchecked Sendable {
    private let lock = NSRecursiveLock()

    public init() {}

    public func withLock<T>(_ body: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body()
    }

    /// Runs `body` on a thread of its own once no one writes the folder, without making the caller wait: a write in
    /// progress ends first. The folder is free again once `body` returns.
    public func whenFree(_ body: @escaping @Sendable () -> Void) {
        let thread = Thread { [self] in withLock(body) }
        thread.name = "ancla.folder-wait"
        thread.start()
    }
}
