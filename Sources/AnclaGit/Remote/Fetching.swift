import CLibgit2
import Foundation

/// The state one remote operation shares with the library's callbacks, which receive it as their payload.
final class RemoteOperation {
    let context: TransportContext
    /// The references a push sent that the remote refused, with the reason it gave.
    var rejectedReferences: [(name: String, reason: String)] = []
    /// Why the transport failed, recorded before it reports a failure to the library, whose own error says less.
    var transportError: GitError?
    /// Replaces the status the remote reports for each pushed reference; set from `GitRepository` in tests.
    var pushStatusForTesting: ((_ reference: String, _ status: String?) -> String?)?

    init(context: TransportContext) {
        self.context = context
    }

    /// Points `callbacks` at this operation: progress reports stop the operation once it is cancelled, and an HTTPS
    /// `address` is reached through the context's client. The operation must outlive every library call made with
    /// `callbacks`.
    func install(in callbacks: inout git_remote_callbacks, reaching address: RemoteURL) {
        if case .https = address { installTransport(in: &callbacks) }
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

    /// Runs `body`; when the operation was cancelled, any failure it reports becomes `.cancelled`, and otherwise
    /// a failure the transport recorded replaces the library's report of it.
    func run(_ body: () throws -> Void) throws {
        try checkCancelled()
        do {
            try withExtendedLifetime(self) { try body() }
        } catch {
            try checkCancelled()
            if let transportError { throw transportError }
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
        operation.install(in: &options.callbacks, reaching: address)
        try operation.run {
            try GitError.call { git_remote_fetch(handle, nil, &options, nil) }
        }
    }

    /// Clones the repository at `address` (HTTPS or a local path) into `destination`, which must not exist or be
    /// empty, and opens it. User information in an HTTPS address is dropped: credentials come from `context`. The new repository gets the same forced settings as any opened one before its files
    /// are written, so links in the remote's history are written as plain files.
    public static func clone(from address: String, to destination: URL, context: TransportContext) throws -> GitRepository {
        try GitRuntime.start()
        let remote = RemoteURL(address)
        try remote.requireReachable()
        // The address is written into the new repository's settings: a password or token in it would stay there.
        var cleanAddress = address
        if case .https(let url, _) = remote { cleanAddress = url.absoluteString }
        let operation = RemoteOperation(context: context)
        var options = git_clone_options()
        try GitError.call { git_clone_options_init(&options, UInt32(GIT_CLONE_OPTIONS_VERSION)) }
        options.checkout_opts.checkout_strategy = GIT_CHECKOUT_SAFE.rawValue
        options.fetch_opts.follow_redirects = GIT_REMOTE_REDIRECT_NONE
        options.repository_cb = { out, path, bare, _ in
            guard let out, let path else { return -1 }
            let code = git_repository_init(out, path, UInt32(bare))
            guard code == 0 else { return code }
            do {
                try GitRepository.addOverrides(to: out.pointee)
                return 0
            } catch {
                git_repository_free(out.pointee)
                out.pointee = nil
                return -1
            }
        }
        operation.install(in: &options.fetch_opts.callbacks, reaching: remote)
        try operation.run {
            var repo: OpaquePointer?
            try GitError.call { git_clone(&repo, cleanAddress, destination.path, &options) }
            git_repository_free(repo)
        }
        guard let repository = try open(destination) else {
            throw GitError(kind: .notFound, message: "The cloned repository could not be opened.")
        }
        return repository
    }
}
