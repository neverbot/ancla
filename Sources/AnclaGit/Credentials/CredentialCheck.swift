import Foundation

/// What trying a credential against the remote found.
public enum CredentialCheck: Equatable, Sendable {
    /// The remote answered and did not refuse it.
    case accepted
    /// The remote refused it, or does not show the repository to it.
    case refused
    /// The remote could not be asked; the credential is neither accepted nor refused.
    case unverified
    case cancelled

    /// The result of a fetch made with the credential: `error` is what it threw, nil when it succeeded.
    public init(error: (any Error)?) {
        guard let error else {
            self = .accepted
            return
        }
        switch (error as? GitError)?.kind {
        case .authentication?, .remoteNotFound?, .notInstalled?: self = .refused
        case .cancelled?: self = .cancelled
        default: self = .unverified
        }
    }
}
