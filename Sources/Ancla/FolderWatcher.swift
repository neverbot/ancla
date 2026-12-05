import CoreServices
import Darwin
import Foundation
import os

/// Reports changes made to the files of a folder, by anyone, through FSEvents. Events arrive on the main queue in
/// batches about 0.3 s apart, as repository-relative paths. Paths with a component starting with `.` (git's
/// folder, the temporary files of a save) are dropped. Works inside the App Sandbox while the folder's
/// security-scoped access is active.
@MainActor
final class FolderWatcher {
    struct Batch {
        /// Changed files and folders, relative to the root.
        var paths: Set<String> = []
        /// Events were coalesced or dropped: any file under the root may have changed.
        var mustScanAll = false
        /// The root itself was moved, renamed or removed (or appeared again).
        var rootChanged = false
        /// A note (`.md`, `.markdown`) or a folder is among the changed paths.
        var touchesNotesOrFolders = false

        init() {}

        /// A batch of files known to have changed, such as the ones an update from the remote wrote.
        init(changed files: [String]) {
            paths = Set(files)
            touchesNotesOrFolders = files.contains(where: FolderWatcher.isNote)
        }
    }

    nonisolated static func isNote(_ path: String) -> Bool {
        let fileExtension = (path as NSString).pathExtension.lowercased()
        return fileExtension == "md" || fileExtension == "markdown"
    }

    private static let log = Logger(subsystem: "com.neverbot.ancla", category: "watch")
    static let latency: CFTimeInterval = 0.3

    /// The root as FSEvents reports it: symbolic links resolved, letter case as on disk.
    let rootPath: String
    private var stream: FSEventStreamRef?
    private let onChange: @MainActor (Batch) -> Void

    /// Starts watching `root`; nil when the stream cannot be created or started.
    init?(root: URL, onChange: @escaping @MainActor (Batch) -> Void) {
        rootPath = Self.canonicalPath(of: root)
        self.onChange = onChange
        var context = FSEventStreamContext(
            version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
        let box = Unmanaged.passRetained(WeakWatcher(self))
        context.info = box.toOpaque()
        context.release = { info in
            guard let info else { return }
            Unmanaged<WeakWatcher>.fromOpaque(info).release()
        }
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, Self.callback, &context, [rootPath] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), Self.latency, flags)
        else {
            box.release()
            Self.log.error("No event stream for the open folder")
            return nil
        }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        guard FSEventStreamStart(stream) else {
            Self.log.error("The event stream for the open folder did not start")
            stop()
            return nil
        }
    }

    /// Stops the stream for good; nothing is reported afterwards.
    func stop() {
        guard let stream else { return }
        self.stream = nil
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    isolated deinit {
        stop()
    }

    /// The path of the open folder as the kernel names it (`F_GETPATH`), so `/var/…` reads `/private/var/…` and the
    /// letter case is the one on disk; the standardised path when the folder cannot be opened.
    static func canonicalPath(of url: URL) -> String {
        let descriptor = open(url.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard descriptor >= 0 else { return url.standardizedFileURL.path }
        defer { close(descriptor) }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return url.standardizedFileURL.path }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Turns event paths into a batch: paths relative to `root`, hidden components dropped.
    nonisolated static func batch(
        paths: [String], flags: [FSEventStreamEventFlags], root: String
    ) -> Batch {
        var batch = Batch()
        let prefix = root.hasSuffix("/") ? root : root + "/"
        for (path, flag) in zip(paths, flags) {
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 {
                batch.rootChanged = true
                continue
            }
            let scanFlags = kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped
            if flag & FSEventStreamEventFlags(scanFlags) != 0 { batch.mustScanAll = true }
            let trimmed = path.hasSuffix("/") ? String(path.dropLast()) : path
            guard trimmed.hasPrefix(prefix) else { continue }
            let relative = String(trimmed.dropFirst(prefix.count))
            guard !relative.isEmpty,
                  !relative.split(separator: "/").contains(where: { $0.hasPrefix(".") })
            else { continue }
            batch.paths.insert(relative)
            if flag & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0 || isNote(relative) {
                batch.touchesNotesOrFolders = true
            }
        }
        return batch
    }

    fileprivate func deliver(paths: [String], flags: [FSEventStreamEventFlags]) {
        guard stream != nil else { return }
        let batch = Self.batch(paths: paths, flags: flags, root: rootPath)
        guard !batch.paths.isEmpty || batch.mustScanAll || batch.rootChanged else { return }
        onChange(batch)
    }

    private static let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
        guard let info else { return }
        let watcher = Unmanaged<WeakWatcher>.fromOpaque(info).takeUnretainedValue()
        let array = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray
        let list = array.compactMap { $0 as? String }
        let flagList = Array(UnsafeBufferPointer(start: flags, count: count))
        // The stream's dispatch queue is the main queue.
        MainActor.assumeIsolated {
            watcher.watcher?.deliver(paths: list, flags: flagList)
        }
    }
}

/// The stream's context: holds the watcher weakly, so the stream never keeps it alive.
private final class WeakWatcher: @unchecked Sendable {
    weak var watcher: FolderWatcher?
    init(_ watcher: FolderWatcher) { self.watcher = watcher }
}
