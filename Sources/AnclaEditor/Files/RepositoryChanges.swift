import Darwin
import Foundation

/// Creating, renaming, copying and removing files and folders of a notes folder by repository-relative path, with
/// the same walk as `RepositoryFiles.read`: every folder on the way is opened from the root with
/// `O_NOFOLLOW | O_DIRECTORY`, so a symbolic link anywhere in the path is refused. Nothing ever replaces an entry
/// that exists: new names are taken with `RENAME_EXCL` or `mkdirat`, which fail when the name is in use.
extension RepositoryFiles {
    public enum ItemKind: Equatable, Sendable {
        case file, folder
    }

    /// Whether `path` is a regular file or a folder. Throws `notARegularFile` for a symbolic link or a special file,
    /// and `system(ENOENT)` when nothing has that name.
    public func kind(of path: String) throws -> ItemKind {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        return try Self.kind(of: name, in: folder)
    }

    /// The names in the folder at `folder` (`""` for the root), hidden ones included, in no particular order.
    public func names(in folder: String) throws -> [String] {
        let descriptor = try openFolder(folder)
        guard let listing = fdopendir(descriptor) else {
            let code = errno
            close(descriptor)
            throw RepositoryFileError.system(code)
        }
        defer { closedir(listing) }
        var names: [String] = []
        while let entry = readdir(listing) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { buffer in
                String(decoding: buffer.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != ".", name != ".." { names.append(name) }
        }
        return names
    }

    /// Gives the file or folder at `path` the name `name` in the same folder. Refuses a symbolic link or special
    /// file, and a name already in use, unless the only difference is letter case and both names are the same entry.
    public func rename(_ path: String, to name: String) throws {
        try Self.checkName(name)
        let (folder, oldName) = try openParent(of: path)
        defer { close(folder) }
        _ = try Self.kind(of: oldName, in: folder)
        if oldName == name { return }
        var flags = UInt32(RENAME_EXCL)
        if oldName.folding(options: .caseInsensitive, locale: nil) == name.folding(options: .caseInsensitive, locale: nil) {
            // On a case-insensitive disk the new spelling names the same entry, which RENAME_EXCL would refuse.
            var old = stat(), new = stat()
            if fstatat(folder, oldName, &old, AT_SYMLINK_NOFOLLOW) == 0, fstatat(folder, name, &new, AT_SYMLINK_NOFOLLOW) == 0,
               old.st_ino == new.st_ino, old.st_dev == new.st_dev
            {
                flags = 0
            }
        }
        guard renameatx_np(folder, oldName, folder, name, flags) == 0 else { throw Self.changeError(errno) }
        _ = fsync(folder)
    }

    /// Moves the file or folder at `path` to `newPath`, in any folder of the repository. Both paths are walked from
    /// the root, so a symbolic link on either way is refused, and so is a name already in use at `newPath` or a
    /// folder moved into itself.
    public func move(_ path: String, to newPath: String) throws {
        guard newPath != path, !newPath.hasPrefix(path + "/") else { throw RepositoryFileError.invalidPath }
        let (from, oldName) = try openParent(of: path)
        defer { close(from) }
        _ = try Self.kind(of: oldName, in: from)
        let (to, newName) = try openParent(of: newPath)
        defer { close(to) }
        try Self.checkName(newName)
        guard renameatx_np(from, oldName, to, newName, UInt32(RENAME_EXCL)) == 0 else { throw Self.changeError(errno) }
        _ = fsync(to)
        _ = fsync(from)
    }

    /// Writes `data` to a new file at `path`; refuses a name already in use.
    public func create(_ data: Data, at path: String, mode: mode_t = 0o644) throws {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        try Self.checkName(name)
        let temporary = Self.temporaryName(for: name)
        let file = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode)
        guard file >= 0 else { throw RepositoryFileError.system(errno) }
        var placed = false
        defer { if !placed { unlinkat(folder, temporary, 0) } }
        do {
            try writeAll(data, to: file)
            guard fchmod(file, mode) == 0 else { throw RepositoryFileError.system(errno) }
            if fcntl(file, F_FULLFSYNC) != 0, fsync(file) != 0 { throw RepositoryFileError.system(errno) }
            close(file)
        } catch {
            close(file)
            throw error
        }
        guard renameatx_np(folder, temporary, folder, name, UInt32(RENAME_EXCL)) == 0 else {
            throw Self.changeError(errno)
        }
        placed = true
        _ = fsync(folder)
    }

    /// Makes an empty folder at `path`; refuses a name already in use.
    public func createFolder(_ path: String) throws {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        try Self.checkName(name)
        guard mkdirat(folder, name, 0o755) == 0 else { throw Self.changeError(errno) }
    }

    /// Copies the regular file at `path` to a new file at `copy`, with the same bytes and permission bits.
    public func copyFile(_ path: String, to copy: String) throws {
        let data = try read(path)
        let executable = try isExecutable(path)
        try create(data, at: copy, mode: executable ? 0o755 : 0o644)
    }

    /// Moves the file or folder at `path` out of the folder with `discard`, by default to the Trash. The path is
    /// walked first, so a symbolic link on the way or at the end is refused; `discard` gets the item's URL.
    public func trash(
        _ path: String,
        using discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        _ = try Self.kind(of: name, in: folder)
        try discard(root.appendingPathComponent(path))
    }

    /// Deletes the regular file at `path`. Refuses a symbolic link, a folder or a special file.
    public func removeFile(_ path: String) throws {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        guard try Self.kind(of: name, in: folder) == .file else { throw RepositoryFileError.notARegularFile }
        guard unlinkat(folder, name, 0) == 0 else { throw Self.error(errno) }
        _ = fsync(folder)
    }

    /// Deletes the folder at `path` when it is empty; throws `alreadyExists` when it holds anything.
    public func removeEmptyFolder(_ path: String) throws {
        let (folder, name) = try openParent(of: path)
        defer { close(folder) }
        guard try Self.kind(of: name, in: folder) == .folder else { throw RepositoryFileError.notARegularFile }
        guard unlinkat(folder, name, AT_REMOVEDIR) == 0 else { throw Self.changeError(errno) }
        _ = fsync(folder)
    }

    /// Opens the folder at `path`, `""` being the root, from the root down.
    private func openFolder(_ path: String) throws -> Int32 {
        guard !path.isEmpty else {
            let root = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            guard root >= 0 else { throw RepositoryFileError.system(errno) }
            return root
        }
        let (parent, name) = try openParent(of: path)
        defer { close(parent) }
        let folder = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw Self.error(errno) }
        return folder
    }

    private static func kind(of name: String, in folder: Int32) throws -> ItemKind {
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { throw error(errno) }
        switch info.st_mode & S_IFMT {
        case S_IFREG: return .file
        case S_IFDIR: return .folder
        default: throw RepositoryFileError.notARegularFile
        }
    }

    /// Refuses names the folder walk would not accept back, and git's own folder.
    private static func checkName(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", !name.unicodeScalars.contains("/"),
              !name.unicodeScalars.contains("\0")
        else { throw RepositoryFileError.invalidPath }
        guard name.lowercased() != ".git" else { throw RepositoryFileError.gitMetadata }
    }

    private static func changeError(_ code: Int32) -> RepositoryFileError {
        code == EEXIST || code == ENOTEMPTY ? .alreadyExists : error(code)
    }
}

/// Names of new and renamed notes and folders, as typed in the note list.
public enum ItemName {
    public enum Problem: Error, Equatable, Sendable {
        case empty
        /// Holds `/` or `:`, which macOS shows in place of each other in file names, or a control character.
        case forbiddenCharacter
        case startsWithDot
        /// Longer than the 255 bytes a file name can hold.
        case tooLong
        case exists
    }

    /// The name a typed note name stands for: trimmed, with `.fileExtension` added unless it ends in `.md` or
    /// `.markdown`.
    public static func note(_ typed: String, fileExtension: String = "md") -> String {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        let lowered = trimmed.lowercased()
        return lowered.hasSuffix(".md") || lowered.hasSuffix(".markdown") ? trimmed : trimmed + "." + fileExtension
    }

    /// The name a typed folder name stands for: trimmed.
    public static func folder(_ typed: String) -> String {
        typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Why `name` cannot be used in a folder holding `siblings`; nil when it can. `current` is the item's own name
    /// when renaming, which the new name may match ignoring case.
    public static func problem(_ name: String, siblings: [String], current: String? = nil) -> Problem? {
        if name.isEmpty { return .empty }
        if name.unicodeScalars.contains(where: { $0 == "/" || $0 == ":" || $0.value < 0x20 || $0.value == 0x7F }) {
            return .forbiddenCharacter
        }
        if name.unicodeScalars.first == "." { return .startsWithDot }
        if name.utf8.count > 255 { return .tooLong }
        let folded = fold(name)
        let taken = siblings.contains { $0 != current && fold($0) == folded }
        return taken ? .exists : nil
    }

    /// `base` with `fileExtension`, or followed by " 2", " 3"… until no name in `taken` matches it ignoring case,
    /// and no name of `stems` matches it without its extension, ignoring case.
    public static func unique(
        _ base: String, fileExtension: String? = nil, among taken: [String], avoidingStems stems: [String] = []
    ) -> String {
        let folded = Set(taken.map(fold))
        let foldedStems = Set(stems.map(fold))
        func named(_ stem: String) -> String { fileExtension.map { stem + "." + $0 } ?? stem }
        func isFree(_ stem: String) -> Bool { !folded.contains(fold(named(stem))) && !foldedStems.contains(fold(stem)) }
        if isFree(base) { return named(base) }
        var number = 2
        while !isFree("\(base) \(number)") { number += 1 }
        return named("\(base) \(number)")
    }

    /// The name of a copy of the file `name`, as macOS names one: `name copy.md`, then `name copy 2.md`…; a copy of
    /// `name copy 2.md` is `name copy 3.md`. `word` is the system language's word for copy.
    public static func copy(of name: String, word: String, among taken: [String]) -> String {
        let fileExtension = (name as NSString).pathExtension
        let stem = fileExtension.isEmpty ? name : (name as NSString).deletingPathExtension
        let marker = " " + word
        var base = stem + marker
        var start = 1
        if stem.hasSuffix(marker) {
            base = stem
            start = 2
        } else if let space = stem.lastIndex(of: " "), let number = Int(stem[stem.index(after: space)...]),
                  stem[..<space].hasSuffix(marker)
        {
            base = String(stem[..<space])
            start = number + 1
        }
        let folded = Set(taken.map(fold))
        func named(_ stem: String) -> String { fileExtension.isEmpty ? stem : stem + "." + fileExtension }
        var number = start
        while true {
            let candidate = named(number == 1 ? base : "\(base) \(number)")
            if !folded.contains(fold(candidate)) { return candidate }
            number += 1
        }
    }

    private static func fold(_ name: String) -> String {
        name.folding(options: [.caseInsensitive], locale: nil).precomposedStringWithCanonicalMapping
    }
}
