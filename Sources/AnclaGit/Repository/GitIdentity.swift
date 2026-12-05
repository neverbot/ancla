import Foundation

/// The name and email address a commit is signed with.
public struct GitIdentity: Equatable, Sendable, Codable {
    public var name: String
    public var email: String

    public init(name: String, email: String) {
        self.name = name
        self.email = email
    }

    /// The identity with surrounding spaces and line breaks removed from both values.
    public var trimmed: GitIdentity {
        GitIdentity(name: name.trimmingCharacters(in: .whitespacesAndNewlines), email: email.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Both values, once trimmed, non-empty and free of line breaks, NUL and angle brackets, which a commit's
    /// header cannot hold.
    public var isValid: Bool {
        let values = trimmed
        guard !values.name.isEmpty, !values.email.isEmpty else { return false }
        let forbidden: Set<Unicode.Scalar> = ["\n", "\r", "\0", "<", ">"]
        return !(values.name.unicodeScalars.contains { forbidden.contains($0) } || values.email.unicodeScalars.contains { forbidden.contains($0) })
    }
}

extension GitRepository {
    /// `user.name` and `user.email` from the repository's own configuration, trimmed; nil unless both are set and
    /// form a valid identity. Configuration outside the repository is never read.
    public func configuredIdentity() -> GitIdentity? {
        guard let name = try? configString("user.name"), let email = try? configString("user.email") else { return nil }
        let identity = GitIdentity(name: name, email: email).trimmed
        return identity.isValid ? identity : nil
    }
}

/// Where the identity a commit is signed with came from.
public enum IdentitySource: Equatable, Sendable {
    /// `user.name` and `user.email` of the repository's own configuration.
    case repository
    /// The name and email address the user saved in the app.
    case app
}

/// Which identity a commit is signed with, or that the user must be asked for one.
public enum IdentityDecision: Equatable, Sendable {
    case use(GitIdentity, IdentitySource)
    /// Nothing the user set applies. `suggestion` (the signed-in GitHub account's name and noreply address) only
    /// prefills the question: it signs nothing until the user confirms it and it is saved in the app.
    case ask(suggestion: GitIdentity?)

    /// The repository's own identity, otherwise the app's; each trimmed and skipped when it is not valid.
    public init(repository: GitIdentity?, app: GitIdentity?, suggestion: GitIdentity?) {
        if let repository, repository.isValid {
            self = .use(repository.trimmed, .repository)
        } else if let app, app.isValid {
            self = .use(app.trimmed, .app)
        } else {
            self = .ask(suggestion: suggestion.flatMap { $0.isValid ? $0.trimmed : nil })
        }
    }

    /// The identity to sign with; nil when the user must be asked.
    public var identity: GitIdentity? {
        if case .use(let identity, _) = self { identity } else { nil }
    }
}
