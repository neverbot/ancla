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
