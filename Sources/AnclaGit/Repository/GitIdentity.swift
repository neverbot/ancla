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
    /// The name and email address saved in the app.
    case app
    /// The GitHub account signed in: its name (or login) and its noreply address.
    case gitHub
}

extension GitIdentity {
    /// The identity a commit is signed with: the repository's own, otherwise the app's, otherwise the one the GitHub
    /// account suggests. Each is trimmed and skipped when it is not valid. Nil when none is, and the user is asked.
    public static func resolve(
        repository: GitIdentity?, app: GitIdentity?, gitHub: GitIdentity?
    ) -> (identity: GitIdentity, source: IdentitySource)? {
        let candidates: [(GitIdentity?, IdentitySource)] = [(repository, .repository), (app, .app), (gitHub, .gitHub)]
        for (identity, source) in candidates {
            if let identity, identity.isValid { return (identity.trimmed, source) }
        }
        return nil
    }
}
