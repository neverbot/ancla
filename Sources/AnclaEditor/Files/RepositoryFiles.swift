import Darwin
import Foundation

public enum RepositoryFileError: Error, Equatable, Sendable {
    case invalidPath
    /// A symbolic link, folder or special file where a regular file was expected, or something other than a folder
    /// (a symbolic link included) on the way to it.
    case notARegularFile
    case tooLarge
    /// A path inside the repository's `.git` folder, in any letter case. Its files belong to git, never to the editor.
    case gitMetadata
    /// Something of that name is already in the folder.
    case alreadyExists
    case system(Int32)
}

/// Reads and writes files of a notes folder by repository-relative path. Every folder on the way is opened from the
/// root with `O_NOFOLLOW | O_DIRECTORY` and the file itself with `O_NOFOLLOW`, so a symbolic link anywhere in the
/// path is refused, even one that appeared after the folder was listed. Writes go to a temporary file in the same
/// folder that is renamed over the target, keeping its permission bits. Paths inside `.git` are refused.
public struct RepositoryFiles: Sendable {
    public static let defaultMaxSize = 8 << 20
    public let root: URL

    public init(root: URL) { self.root = root }

    public func read(_ path: String, maxSize: Int = defaultMaxSize) throws -> Data {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        // O_NONBLOCK: opening a FIFO must not wait for a writer; it is refused right after by fstat.
        let file = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { throw Self.error(errno) }
        defer { close(file) }
        var info = stat()
        guard fstat(file, &info) == 0 else { throw RepositoryFileError.system(errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw RepositoryFileError.notARegularFile }
        guard info.st_size <= maxSize else { throw RepositoryFileError.tooLarge }
        let size = Int(info.st_size)
        var data = Data(count: size)
        guard size > 0 else { return data }
        try data.withUnsafeMutableBytes { buffer in
            var done = 0
            while done < size {
                let count = Darwin.read(file, buffer.baseAddress! + done, size - done)
                if count < 0, errno == EINTR { continue }
                // Zero bytes before `size`: the file shrank while being read.
                guard count > 0 else { throw RepositoryFileError.system(count == 0 ? EIO : errno) }
                done += count
            }
        }
        return data
    }

    /// The modification date of the regular file at `path`, found with the same walk as `read`.
    public func modificationDate(_ path: String) throws -> Date {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.error(errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw RepositoryFileError.notARegularFile }
        let time = info.st_mtimespec
        return Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1_000_000_000)
    }

    /// True when the regular file at `path` has any execute bit set, found with the same walk as `read`.
    public func isExecutable(_ path: String) throws -> Bool {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw Self.error(errno) }
        guard info.st_mode & S_IFMT == S_IFREG else { throw RepositoryFileError.notARegularFile }
        return info.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH) != 0
    }

    /// Saves by replacing the file with a renamed temporary file, so extended attributes, ACLs and Finder tags of the
    /// previous file are not kept. The data reaches the disk (`F_FULLFSYNC`) before the rename.
    public func write(_ data: Data, to path: String) throws {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        var mode: mode_t = 0o644
        var info = stat()
        if fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 {
            guard info.st_mode & S_IFMT == S_IFREG else { throw RepositoryFileError.notARegularFile }
            // Permission bits only: set-user-ID, set-group-ID and sticky bits are not carried over.
            mode = info.st_mode & 0o777
        } else if errno != ENOENT {
            throw Self.error(errno)
        }
        let temporary = Self.temporaryName(for: name)
        let file = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard file >= 0 else { throw RepositoryFileError.system(errno) }
        var renamed = false
        defer { if !renamed { unlinkat(folder, temporary, 0) } }
        do {
            try writeAll(data, to: file)
            // fchmod: the umask may have narrowed the mode given to openat.
            guard fchmod(file, mode) == 0 else { throw RepositoryFileError.system(errno) }
            // fsync alone leaves the data in the drive's cache; F_FULLFSYNC is refused by some file systems.
            if fcntl(file, F_FULLFSYNC) != 0, fsync(file) != 0 { throw RepositoryFileError.system(errno) }
            close(file)
        } catch {
            close(file)
            throw error
        }
        // renameat replaces whatever entry has the name, a symbolic link included, and never follows it.
        guard renameat(folder, temporary, folder, name) == 0 else { throw Self.error(errno) }
        renamed = true
        // Makes the rename itself durable. Best effort: the file is already in place.
        _ = fsync(folder)
    }

    /// A hidden name next to the target, under the 255-byte name limit whatever the target's length.
    static func temporaryName(for name: String) -> String {
        var prefix = ""
        var bytes = 0
        for scalar in name.unicodeScalars {
            let length = String(scalar).utf8.count
            guard bytes + length <= 200 else { break }
            prefix.unicodeScalars.append(scalar)
            bytes += length
        }
        return ".\(prefix).\(UInt32.random(in: 0...UInt32.max)).tmp"
    }

    /// Opens the folder holding `path` and returns it with the last component. Components are split on the `/`
    /// scalar: a `/` followed by a combining mark is one `Character` but still a separator on disk.
    func openParent(of path: String) throws -> (Int32, String) {
        let components = path.unicodeScalars.split(separator: "/", omittingEmptySubsequences: false)
            .map { String(String.UnicodeScalarView($0)) }
        guard let last = components.last, !path.unicodeScalars.contains("\0"),
              components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." })
        else { throw RepositoryFileError.invalidPath }
        guard !components.contains(where: { $0.lowercased() == ".git" }) else { throw RepositoryFileError.gitMetadata }
        var folder = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { throw RepositoryFileError.system(errno) }
        for component in components.dropLast() {
            let next = openat(folder, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno
            close(folder)
            guard next >= 0 else { throw Self.error(code) }
            folder = next
        }
        return (folder, last)
    }

    func writeAll(_ data: Data, to file: Int32) throws {
        try data.withUnsafeBytes { buffer in
            var done = 0
            while done < buffer.count {
                let count = Darwin.write(file, buffer.baseAddress! + done, buffer.count - done)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw RepositoryFileError.system(errno) }
                done += count
            }
        }
    }

    /// ELOOP: the last component is a symbolic link (O_NOFOLLOW). ENOTDIR: a component on the way is not a folder,
    /// which includes a symbolic link opened with O_DIRECTORY | O_NOFOLLOW. EISDIR: a folder where a file was expected.
    static func error(_ code: Int32) -> RepositoryFileError {
        code == ELOOP || code == ENOTDIR || code == EISDIR ? .notARegularFile : .system(code)
    }
}
