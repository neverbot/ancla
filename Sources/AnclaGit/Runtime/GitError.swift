import CLibgit2

/// A failure reported by the git library, with its message already redacted.
public struct GitError: Error, Equatable, Sendable, CustomStringConvertible {
    public enum Kind: Equatable, Sendable {
        case notFound
        case exists
        case ambiguous
        case bufferTooShort
        case nonFastForward
        /// A checkout would overwrite local changes.
        case conflict
        case locked
        case mergeConflict
        case unbornBranch
        /// The repository belongs to another user.
        case notOwned
        case authentication
        /// The account can sign in but cannot reach the repository.
        case notInstalled
        /// The remote's server has no repository at the address, or does not show it to this account.
        case remoteNotFound
        case network
        case timeout
        case cancelled
        case unsupportedRemote
        case uncommittedChanges
        /// A commit is needed and no name and email address were given for it.
        case identityMissing
        /// These files hold conflict markers the app wrote; they are not committed unless the user insists.
        case conflictMarkers([String])
        case other(Int32)
    }

    public let kind: Kind
    public let message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = Redactor.redact(message)
    }

    public var description: String { message }

    /// Returns `code` when it is not negative; otherwise throws the library's last error for this thread and
    /// clears it, so a later failure that sets no message is not reported with this one's.
    @discardableResult
    public static func check(_ code: Int32) throws -> Int32 {
        guard code < 0 else { return code }
        let error = last(code)
        git_error_clear()
        throw error
    }

    /// Clears the thread's last error, runs `body` and checks the code it returns, so a message left by an earlier
    /// call is never reported for this one.
    @discardableResult
    public static func call(_ body: () -> Int32) throws -> Int32 {
        git_error_clear()
        return try check(body())
    }

    /// The library's last error on this thread, classified by the code the failing call returned.
    static func last(_ code: Int32) -> GitError {
        var message = ""
        var errorClass = GIT_ERROR_NONE.rawValue
        // With nothing recorded the library returns a placeholder "no error" entry of class GIT_ERROR_NONE.
        if let error = git_error_last(), error.pointee.klass != Int32(GIT_ERROR_NONE.rawValue) {
            errorClass = UInt32(bitPattern: error.pointee.klass)
            if let text = error.pointee.message { message = String(cString: text) }
            if message == "no error" { message = "" }
        }
        if message.isEmpty { message = "The git operation failed (\(code))." }
        return GitError(kind: kind(code: code, errorClass: errorClass, message: message), message: message)
    }

    private static func kind(code: Int32, errorClass: UInt32, message: String) -> Kind {
        switch code {
        case GIT_ENOTFOUND.rawValue: return .notFound
        case GIT_EEXISTS.rawValue: return .exists
        case GIT_EAMBIGUOUS.rawValue: return .ambiguous
        case GIT_EBUFS.rawValue: return .bufferTooShort
        case GIT_ENONFASTFORWARD.rawValue: return .nonFastForward
        case GIT_ECONFLICT.rawValue: return .conflict
        case GIT_ELOCKED.rawValue: return .locked
        case GIT_EMERGECONFLICT.rawValue, GIT_EUNMERGED.rawValue: return .mergeConflict
        case GIT_EUNBORNBRANCH.rawValue: return .unbornBranch
        case GIT_EAUTH.rawValue: return .authentication
        case GIT_EUNCOMMITTED.rawValue: return .uncommittedChanges
        case GIT_EOWNER.rawValue: return .notOwned
        case GIT_TIMEOUT.rawValue: return .timeout
        case GIT_ECERTIFICATE.rawValue: return .network
        case GIT_EUSER.rawValue: return .cancelled
        default: break
        }
        if errorClass == GIT_ERROR_NET.rawValue {
            if message == GitRuntime.refusedTransportMessage || message == "unsupported URL protocol" {
                return .unsupportedRemote
            }
            return .network
        }
        return .other(code)
    }
}
