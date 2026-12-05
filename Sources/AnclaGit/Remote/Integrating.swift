import CLibgit2
import Darwin
import Foundation

/// What bringing the remote branch into the local one did.
public enum IntegrateResult: Equatable, Sendable {
    case upToDate
    /// The branch moved to the remote's commit; the paths whose content changed in the working folder.
    case fastForwarded(changed: [String])
    /// A merge commit was made; the paths whose content changed in the working folder.
    case merged(changed: [String])
    /// The merge stopped with these paths in conflict; the snapshot holds the bytes it wrote.
    case conflicts([String], MergeSnapshot)
    /// Updating the folder would overwrite uncommitted work in these paths; nothing was changed.
    case blockedByLocalChanges([String])
    /// The remote branch does not exist yet.
    case nothingOnRemote
}

/// The working-folder bytes a merge wrote, by path, so an undo can prove nothing was edited since.
public struct MergeSnapshot: Equatable, Sendable {
    public let files: [String: Data]

    public init(files: [String: Data]) {
        self.files = files
    }
}

extension GitRepository {
    /// Brings `refs/remotes/<remote>/<branch>`, as the last fetch left it, into HEAD's branch.
    ///
    /// When the local branch has no commits of its own the folder is updated in safe mode: a file is written only
    /// when the folder still holds what HEAD has, and a file that is untracked, ignored or edited and not committed
    /// is never overwritten or removed. If any is in the way, nothing is written, HEAD stays and the result is
    /// `.blockedByLocalChanges` with those paths. Symbolic links in a commit are written as plain files holding
    /// the link's target, and paths a commit should never create (such as `.git` in any spelling) are refused.
    ///
    /// Histories that diverged need a merge, which this does not make: they are reported as blocked with no paths.
    public func integrate(_ remote: RemoteInfo) throws -> IntegrateResult {
        switch state {
        case .clean: break
        case .merging: throw GitError(kind: .mergeConflict, message: "A merge is in progress.")
        case .other(let operation):
            throw GitError(kind: .locked, message: "The repository is in the middle of a \(operation) started by another program.")
        }
        guard let branch = headBranch else {
            throw GitError(kind: .other(GIT_EINVALID.rawValue), message: "HEAD does not name a branch.")
        }

        var target: OpaquePointer?
        git_error_clear()
        let code = git_reference_lookup(&target, pointer, "refs/remotes/\(remote.name)/\(remote.remoteBranch)")
        if code == GIT_ENOTFOUND.rawValue {
            git_error_clear()
            return .nothingOnRemote
        }
        try GitError.check(code)
        defer { git_reference_free(target) }

        var annotated: OpaquePointer?
        try GitError.call { git_annotated_commit_from_ref(&annotated, pointer, target) }
        defer { git_annotated_commit_free(annotated) }
        var analysis = git_merge_analysis_t(rawValue: 0)
        var preference = git_merge_preference_t(rawValue: 0)
        var heads: [OpaquePointer?] = [annotated]
        try GitError.call { git_merge_analysis(&analysis, &preference, pointer, &heads, 1) }

        func has(_ flag: git_merge_analysis_t) -> Bool { analysis.rawValue & flag.rawValue != 0 }
        if has(GIT_MERGE_ANALYSIS_UP_TO_DATE) { return .upToDate }
        if has(GIT_MERGE_ANALYSIS_UNBORN) || has(GIT_MERGE_ANALYSIS_FASTFORWARD) {
            guard let id = git_annotated_commit_id(annotated)?.pointee else {
                throw GitError(kind: .notFound, message: "The remote branch has no commit.")
            }
            return try fastForward(branch: branch, to: id)
        }
        return .blockedByLocalChanges([])
    }

    private func fastForward(branch: String, to id: git_oid) throws -> IntegrateResult {
        var id = id
        var commit: OpaquePointer?
        try GitError.call { git_commit_lookup(&commit, pointer, &id) }
        defer { git_commit_free(commit) }
        var newTree: OpaquePointer?
        try GitError.call { git_commit_tree(&newTree, commit) }
        defer { git_tree_free(newTree) }

        let old = try headCommit()
        defer { git_commit_free(old) }
        var oldTree: OpaquePointer?
        if let old { try GitError.call { git_commit_tree(&oldTree, old) } }
        defer { git_tree_free(oldTree) }
        let oldID = old.flatMap { git_commit_id($0)?.pointee }

        let changed = try changedPaths(from: oldTree, to: newTree)
        if let blocked = try checkoutSafely(from: oldTree, to: newTree, changed: changed) {
            return .blockedByLocalChanges(blocked)
        }

        let name = "refs/heads/\(branch)"
        let message = "pull: fast-forward"
        var moved: OpaquePointer?
        if var oldID {
            // Moves the branch only if nothing else moved it since HEAD was read.
            try GitError.call { git_reference_create_matching(&moved, pointer, name, &id, 1, &oldID, message) }
        } else {
            try GitError.call { git_reference_create(&moved, pointer, name, &id, 0, message) }
        }
        git_reference_free(moved)
        return .fastForwarded(changed: changed)
    }

    /// Updates the folder and the index from `oldTree` (HEAD's) to `newTree` in safe mode; `changed` lists the
    /// paths that differ between the two. Returns the paths that block it, having written nothing, or nil once it is
    /// done.
    ///
    /// Symbolic links are written as plain files holding the link's target, and the library counts such a file as
    /// edited whenever the incoming commit changes or removes the link. When every blocking path is one of those
    /// files and still holds exactly the target HEAD records, those files are replaced first, together with any
    /// incoming file inside a folder that takes the place of one (nothing can be there locally: the place holds a
    /// file); then the other changed paths are updated in safe mode.
    private func checkoutSafely(from oldTree: OpaquePointer?, to newTree: OpaquePointer?, changed: [String]) throws -> [String]? {
        guard let blocked = try checkout(newTree, force: false, paths: nil) else { return nil }
        let links = try unchangedLinkFiles(blocked, in: oldTree)
        guard !links.isEmpty, links.count == blocked.count else { return blocked }
        let replaced = Set(links + changed.filter { path in links.contains { path.hasPrefix($0 + "/") } })
        _ = try checkout(newTree, force: true, paths: replaced.sorted())
        let rest = changed.filter { !replaced.contains($0) }
        // An empty list would mean every path.
        if rest.isEmpty { return nil }
        return try checkout(newTree, force: false, paths: rest)
    }

    /// Checks out `tree`, limited to exactly `paths` when given (an empty list means every path). In safe mode a file that is untracked, ignored or
    /// differs from HEAD is never overwritten or removed: the paths in the way are returned and nothing is written
    /// (the library finds every conflict before it writes). Forced mode overwrites without asking.
    private func checkout(_ tree: OpaquePointer?, force: Bool, paths: [String]?) throws -> [String]? {
        final class Blocked { var paths: [String] = [] }
        let blocked = Blocked()
        var options = git_checkout_options()
        try GitError.call { git_checkout_options_init(&options, UInt32(GIT_CHECKOUT_OPTIONS_VERSION)) }
        options.checkout_strategy = force
            ? GIT_CHECKOUT_FORCE.rawValue | GIT_CHECKOUT_DISABLE_PATHSPEC_MATCH.rawValue
            : GIT_CHECKOUT_SAFE.rawValue | GIT_CHECKOUT_DONT_OVERWRITE_IGNORED.rawValue
        options.notify_flags = GIT_CHECKOUT_NOTIFY_CONFLICT.rawValue
        options.notify_payload = Unmanaged.passUnretained(blocked).toOpaque()
        options.notify_cb = { _, path, _, _, _, payload in
            if let path, let payload {
                Unmanaged<Blocked>.fromOpaque(payload).takeUnretainedValue().paths.append(String(cString: path))
            }
            return 0
        }
        let strings = (paths ?? []).map { strdup($0) }
        defer { strings.forEach { free($0) } }
        var pointers: [UnsafeMutablePointer<CChar>?] = strings
        git_error_clear()
        let code = withExtendedLifetime(blocked) {
            pointers.withUnsafeMutableBufferPointer { buffer in
                if paths != nil { options.paths = git_strarray(strings: buffer.baseAddress, count: buffer.count) }
                return git_checkout_tree(pointer, tree, &options)
            }
        }
        if code == GIT_ECONFLICT.rawValue {
            git_error_clear()
            return Array(Set(blocked.paths)).sorted()
        }
        try GitError.check(code)
        return nil
    }

    /// Those of `paths` that HEAD's tree records as symbolic links and that are, in the folder, regular files
    /// holding exactly the link's target.
    private func unchangedLinkFiles(_ paths: [String], in tree: OpaquePointer?) throws -> [String] {
        guard let tree else { return [] }
        return try paths.filter { path in
            var entry: OpaquePointer?
            git_error_clear()
            guard git_tree_entry_bypath(&entry, tree, path) == 0 else {
                git_error_clear()
                return false
            }
            defer { git_tree_entry_free(entry) }
            guard git_tree_entry_filemode(entry) == GIT_FILEMODE_LINK, let recorded = git_tree_entry_id(entry),
                  let data = regularFileContents(path)
            else { return false }
            var id = git_oid()
            try data.withUnsafeBytes { bytes in
                try GitError.call { git_odb_hash(&id, bytes.baseAddress, bytes.count, GIT_OBJECT_BLOB) }
            }
            return git_oid_equal(&id, recorded) != 0
        }
    }

    /// The bytes of the regular file at `path` in the folder; nil for anything else, and when any component of the
    /// path is a link.
    private func regularFileContents(_ path: String) -> Data? {
        var components = path.split(separator: "/").map(String.init)
        guard let name = components.popLast() else { return nil }
        var folder = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        for component in components {
            guard folder >= 0 else { return nil }
            let next = openat(folder, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(folder)
            folder = next
        }
        guard folder >= 0 else { return nil }
        let descriptor = openat(folder, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        close(folder)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return try? handle.readToEnd() ?? Data()
    }

    /// The paths whose content or presence differs between two trees, sorted. A nil tree is empty.
    private func changedPaths(from old: OpaquePointer?, to new: OpaquePointer?) throws -> [String] {
        var diff: OpaquePointer?
        try GitError.call { git_diff_tree_to_tree(&diff, pointer, old, new, nil) }
        defer { git_diff_free(diff) }
        var paths = Set<String>()
        for position in 0..<git_diff_num_deltas(diff) {
            guard let delta = git_diff_get_delta(diff, position)?.pointee else { continue }
            for file in [delta.old_file, delta.new_file] {
                if let path = file.path { paths.insert(String(cString: path)) }
            }
        }
        return paths.sorted()
    }
}
