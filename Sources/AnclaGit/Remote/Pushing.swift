import CLibgit2
import Foundation

extension RemoteOperation {
    /// Adds what a push needs to `callbacks` (after `install`): progress reports stop the push once it is cancelled,
    /// and every reference the remote refuses is recorded in `rejectedReferences`.
    func installPush(in callbacks: inout git_remote_callbacks) {
        install(in: &callbacks)
        callbacks.push_transfer_progress = { _, _, _, payload in
            RemoteOperation.from(payload)?.progressAnswer ?? GIT_EUSER.rawValue
        }
        callbacks.pack_progress = { _, _, _, payload in
            RemoteOperation.from(payload)?.progressAnswer ?? GIT_EUSER.rawValue
        }
        callbacks.push_update_reference = { name, status, payload in
            guard let operation = RemoteOperation.from(payload) else { return GIT_EUSER.rawValue }
            if let status {
                let reference = name.map { String(cString: $0) } ?? ""
                operation.rejectedReferences.append((reference, String(cString: status)))
            }
            return 0
        }
    }
}

extension GitRepository {
    /// Pushes HEAD's branch to `remote.remoteBranch` on the remote, and makes that branch the upstream when the
    /// branch had none (the same setting `git push -u` writes).
    ///
    /// Throws `.nonFastForward` when the remote branch has commits HEAD does not contain (fetch and integrate, then
    /// push again); `.unsupportedRemote` before any connection when the address the push would use is not HTTPS or
    /// a local path; `.cancelled` once `context.cancellation` is set. Refuses with `.mergeConflict` while a merge is
    /// in progress and with `.locked` while an interrupted update waits, a detached HEAD or a branch without
    /// commits, so a push never sends a state the folder has not settled.
    public func push(_ remote: RemoteInfo, context: TransportContext) throws {
        let operation = RemoteOperation(context: context)
        try operation.checkCancelled()
        if hasInterruptedUpdate {
            throw GitError(kind: .locked, message: "An update from the remote did not finish. Sync again to complete it.")
        }
        switch state {
        case .clean: break
        case .merging: throw GitError(kind: .mergeConflict, message: "A merge is in progress.")
        case .other(let name):
            throw GitError(kind: .locked, message: "The repository is in the middle of a \(name) started by another program.")
        }
        guard let branch = headBranch else {
            throw GitError(kind: .other(GIT_EINVALID.rawValue), message: "HEAD does not name a branch.")
        }
        guard !isUnborn else {
            throw GitError(kind: .unbornBranch, message: "The branch has no commit to push.")
        }

        var handle: OpaquePointer?
        try GitError.call { git_remote_lookup(&handle, pointer, remote.name) }
        defer { git_remote_free(handle) }
        // The address the library will push to, rewriting rules applied, read now.
        let address = (git_remote_pushurl(handle) ?? git_remote_url(handle)).map { RemoteURL(String(cString: $0)) } ?? .unknown("")
        try address.requireReachable()

        var options = git_push_options()
        try GitError.call { git_push_options_init(&options, UInt32(GIT_PUSH_OPTIONS_VERSION)) }
        options.follow_redirects = GIT_REMOTE_REDIRECT_NONE
        operation.installPush(in: &options.callbacks)
        let refspec = "refs/heads/\(branch):refs/heads/\(remote.remoteBranch)"
        try operation.run {
            try refspec.withCString { text in
                var strings: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: text)]
                try strings.withUnsafeMutableBufferPointer { buffer in
                    var array = git_strarray(strings: buffer.baseAddress, count: 1)
                    try GitError.call { git_remote_push(handle, &array, &options) }
                }
            }
        }
        if let rejection = operation.rejectedReferences.first {
            throw Self.pushRejection(rejection.reason)
        }

        if !remote.hasUpstream {
            var local: OpaquePointer?
            try GitError.call { git_branch_lookup(&local, pointer, branch, GIT_BRANCH_LOCAL) }
            defer { git_reference_free(local) }
            try GitError.call { git_branch_set_upstream(local, "\(remote.name)/\(remote.remoteBranch)") }
        }
    }

    /// The error for a reference the remote refused with `reason`: `.nonFastForward` when the remote has commits the
    /// push did not include, which another fetch and integrate resolve.
    static func pushRejection(_ reason: String) -> GitError {
        let lowered = reason.lowercased()
        if ["non-fast-forward", "fetch first", "rejected", "stale info"].contains(where: lowered.contains) {
            return GitError(kind: .nonFastForward, message: "The remote has changes that are not here yet.")
        }
        return GitError(kind: .other(GIT_ERROR.rawValue), message: "The remote refused the update: \(reason)")
    }

    /// Whether HEAD has commits that `refs/remotes/<remote>/<branch>` does not point at: true when that reference
    /// is missing, false for a branch without commits.
    func hasUnpushedCommits(_ remote: RemoteInfo) throws -> Bool {
        guard !isUnborn else { return false }
        var head = git_oid()
        try GitError.call { git_reference_name_to_id(&head, pointer, "HEAD") }
        var tracked = git_oid()
        git_error_clear()
        let code = git_reference_name_to_id(&tracked, pointer, "refs/remotes/\(remote.name)/\(remote.remoteBranch)")
        if code == GIT_ENOTFOUND.rawValue {
            git_error_clear()
            return true
        }
        try GitError.check(code)
        return git_oid_equal(&head, &tracked) == 0
    }
}
