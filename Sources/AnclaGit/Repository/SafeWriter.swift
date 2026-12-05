import Darwin
import Foundation

/// Reads, writes and removes files inside a folder without following symbolic links: every path is walked from
/// the folder one component at a time, refusing any component that is a link, so a link planted inside the folder
/// can never send a write elsewhere. Writes go to a temporary file in the same folder, then replace the target.
enum SafeWriter {
    /// Writes `data` to `relative` under `root`, creating nothing but the file itself, executable when `executable`.
    static func write(_ data: Data, to relative: String, under root: URL, executable: Bool = false) throws {
        let (folder, name) = try openParent(of: relative, under: root)
        defer { close(folder) }
        let temporary = ".\(name).\(UInt32.random(in: 1...UInt32.max)).tmp"
        let descriptor = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw failure("create", relative) }
        if executable {
            // Executable by whoever may read it, as git checks such a file out.
            var info = stat()
            if fstat(descriptor, &info) == 0 {
                let readable = info.st_mode & 0o444
                fchmod(descriptor, (info.st_mode & 0o777) | (readable >> 2))
            }
        }
        var written = 0
        let ok = data.withUnsafeBytes { bytes -> Bool in
            while written < bytes.count {
                let count = Darwin.write(descriptor, bytes.baseAddress! + written, bytes.count - written)
                if count < 0 {
                    if errno == EINTR { continue }
                    return false
                }
                written += count
            }
            return fsync(descriptor) == 0
        }
        close(descriptor)
        guard ok, renameat(folder, temporary, folder, name) == 0 else {
            let error = failure("write", relative)
            unlinkat(folder, temporary, 0)
            throw error
        }
    }

    /// The bytes of the regular file at `relative`; nil when nothing is there.
    static func read(_ relative: String, under root: URL) throws -> Data? {
        let folder: Int32
        let name: String
        do {
            (folder, name) = try openParent(of: relative, under: root)
        } catch let error as GitError where error.kind == .notFound {
            return nil
        }
        defer { close(folder) }
        let descriptor = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if descriptor < 0, errno == ENOENT { return nil }
        guard descriptor >= 0 else { throw failure("read", relative) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            throw GitError(kind: .other(-1), message: "\(relative) is not a regular file.")
        }
        return try handle.readToEnd() ?? Data()
    }

    /// Removes the file at `relative`; nothing happens when it is already gone.
    static func remove(_ relative: String, under root: URL) throws {
        let folder: Int32
        let name: String
        do {
            (folder, name) = try openParent(of: relative, under: root)
        } catch let error as GitError where error.kind == .notFound {
            return
        }
        defer { close(folder) }
        guard unlinkat(folder, name, 0) == 0 || errno == ENOENT else { throw failure("remove", relative) }
    }

    /// Whether anything, a link included, sits at `relative`.
    static func exists(_ relative: String, under root: URL) -> Bool {
        guard let (folder, name) = try? openParent(of: relative, under: root) else { return false }
        defer { close(folder) }
        var info = stat()
        return fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0
    }

    /// The file type (`S_IFREG`, `S_IFDIR`, `S_IFLNK`…) of what sits at `relative`, without following a link; nil
    /// when nothing is there. Throws when a folder on the way is a link or not a folder.
    static func type(of relative: String, under root: URL) throws -> mode_t? {
        let folder: Int32
        let name: String
        do {
            (folder, name) = try openParent(of: relative, under: root)
        } catch let error as GitError where error.kind == .notFound {
            return nil
        }
        defer { close(folder) }
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return nil }
            throw failure("inspect", relative)
        }
        return info.st_mode & S_IFMT
    }

    /// Every file and link inside the folder at `relative`, at any depth, as paths relative to `root`; folders
    /// are entered, never through a link. Throws when the folder cannot be read.
    static func contents(of relative: String, under root: URL) throws -> [String] {
        let (parent, name) = try openParent(of: relative, under: root)
        let folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        close(parent)
        guard folder >= 0 else { throw failure("open", relative) }
        var found: [String] = []
        try list(folder, prefix: relative, into: &found)
        return found
    }

    /// Lists the open folder `folder` into `found` and closes it.
    private static func list(_ folder: Int32, prefix: String, into found: inout [String]) throws {
        guard let stream = fdopendir(folder) else {
            close(folder)
            throw failure("list", prefix)
        }
        defer { closedir(stream) }
        while let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { bytes in
                String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            }
            if name == "." || name == ".." { continue }
            let path = prefix + "/" + name
            var info = stat()
            guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw failure("inspect", path) }
            if info.st_mode & S_IFMT == S_IFDIR {
                let child = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard child >= 0 else { throw failure("open", path) }
                try list(child, prefix: path, into: &found)
            } else {
                found.append(path)
            }
        }
    }

    /// The open parent folder of `relative` and the last component. Throws `.notFound` when a folder on the way is
    /// missing, and refuses links, `.`, `..` and empty components.
    private static func openParent(of relative: String, under root: URL) throws -> (Int32, String) {
        var components = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard let name = components.popLast(),
              (components + [name]).allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw GitError(kind: .other(-1), message: "\(relative) is not a path inside the folder.") }
        var folder = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { throw failure("open", root.lastPathComponent) }
        for component in components {
            let next = openat(folder, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno
            close(folder)
            guard next >= 0 else {
                if code == ENOENT { throw GitError(kind: .notFound, message: "\(relative) does not exist.") }
                errno = code
                throw failure("open", relative)
            }
            folder = next
        }
        return (folder, name)
    }

    private static func failure(_ action: String, _ relative: String) -> GitError {
        let reason = String(cString: strerror(errno))
        return GitError(kind: .other(-1), message: "Could not \(action) \(relative): \(reason).")
    }
}
