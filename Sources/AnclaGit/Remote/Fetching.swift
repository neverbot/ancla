import CLibgit2
import Foundation

/// The state one remote operation shares with the library's callbacks, which receive it as their payload.
final class RemoteOperation {
    let context: TransportContext
    /// The references a push sent that the remote refused, with the reason it gave.
    var rejectedReferences: [(name: String, reason: String)] = []
    /// Replaces the status the remote reports for each pushed reference; set from `GitRepository` in tests.
    var pushStatusForTesting: ((_ reference: String, _ status: String?) -> String?)?

    init(context: TransportContext) {
        self.context = context
    }

    /// Points `callbacks` at this operation: progress reports stop the operation once it is cancelled. The
    /// operation must outlive every library call made with `callbacks`.
    func install(in callbacks: inout git_remote_callbacks) {
        callbacks.payload = Unmanaged.passUnretained(self).toOpaque()
        callbacks.transfer_progress = { _, payload in
            RemoteOperation.from(payload)?.progressAnswer ?? GIT_EUSER.rawValue
        }
        callbacks.sideband_progress = { _, _, payload in
            RemoteOperation.from(payload)?.progressAnswer ?? GIT_EUSER.rawValue
        }
    }

    /// What a progress callback returns: 0 to go on, `GIT_EUSER` to stop.
    var progressAnswer: Int32 {
        context.cancellation.isCancelled ? GIT_EUSER.rawValue : 0
    }

    static func from(_ payload: UnsafeMutableRawPointer?) -> RemoteOperation? {
        payload.map { Unmanaged<RemoteOperation>.fromOpaque($0).takeUnretainedValue() }
    }

    /// Runs `body`; when the operation was cancelled, any failure it reports becomes `.cancelled`.
    func run(_ body: () throws -> Void) throws {
        try checkCancelled()
        do {
            try withExtendedLifetime(self) { try body() }
        } catch {
            try checkCancelled()
            throw error
        }
    }

    func checkCancelled() throws {
        if context.cancellation.isCancelled { throw GitError.cancelled }
    }
}

extension GitError {
    static let cancelled = GitError(kind: .cancelled, message: "The operation was cancelled.")
}

extension RemoteURL {
    /// Throws `.unsupportedRemote` for addresses the app never connects to: SSH, the git protocol, plain HTTP and
    /// addresses it cannot classify.
    func requireReachable() throws {
        let reason: String
        switch self {
        case .https, .local: return
        case .ssh: reason = "This remote's address uses SSH. Only HTTPS addresses can be synced."
        case .gitProtocol: reason = "This remote's address uses the unencrypted git protocol. Only HTTPS addresses can be synced."
        case .insecureHTTP: reason = "This remote's address uses unencrypted HTTP. Only HTTPS addresses can be synced."
        case .unknown: reason = "This remote's address is not one that can be synced."
        }
        throw GitError(kind: .unsupportedRemote, message: reason)
    }
}

extension GitRepository {
    /// Downloads the remote's branches into `refs/remotes/<remote>/…` with the remote's configured refspecs. Throws
    /// `.unsupportedRemote` before any connection when the address the library would use is not HTTPS or a local
    /// path, and `.cancelled` once `context.cancellation` is set.
    public func fetch(_ remote: RemoteInfo, context: TransportContext) throws {
        let operation = RemoteOperation(context: context)
        try operation.checkCancelled()
        var handle: OpaquePointer?
        try GitError.call { git_remote_lookup(&handle, pointer, remote.name) }
        defer { git_remote_free(handle) }
        // The address as the library will use it, rewriting rules applied, read now: the configuration may have
        // changed since `remote` was made.
        let address = git_remote_url(handle).map { RemoteURL(String(cString: $0)) } ?? .unknown("")
        try address.requireReachable()

        var options = git_fetch_options()
        try GitError.call { git_fetch_options_init(&options, UInt32(GIT_FETCH_OPTIONS_VERSION)) }
        options.prune = GIT_FETCH_PRUNE_UNSPECIFIED
        options.download_tags = GIT_REMOTE_DOWNLOAD_TAGS_AUTO
        options.update_fetchhead = 1
        options.follow_redirects = GIT_REMOTE_REDIRECT_NONE
        operation.install(in: &options.callbacks)
        try operation.run {
            try GitError.call { git_remote_fetch(handle, nil, &options, nil) }
        }
    }
}
