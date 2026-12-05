import Foundation

/// The credentials kept for one host. Its descriptions and its mirror never show the tokens.
public struct StoredAccount: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Signed in through the GitHub App; the access token expires and is renewed with the refresh token.
        case gitHubApp
        /// A token the user pasted.
        case token
    }

    public var host: String
    public var kind: Kind
    public var username: String
    public var accessToken: String
    public var accessExpiry: Date?
    public var refreshToken: String?
    public var refreshExpiry: Date?
    /// The GitHub login of the account, when known.
    public var login: String?

    public init(
        host: String, kind: Kind, username: String, accessToken: String, accessExpiry: Date? = nil,
        refreshToken: String? = nil, refreshExpiry: Date? = nil, login: String? = nil
    ) {
        self.host = host
        self.kind = kind
        self.username = username
        self.accessToken = accessToken
        self.accessExpiry = accessExpiry
        self.refreshToken = refreshToken
        self.refreshExpiry = refreshExpiry
        self.login = login
    }

    /// Reads an account from the form `encoded()` produces.
    public init(encoded data: Data) throws {
        do {
            self = try JSONDecoder().decode(StoredAccount.self, from: data)
        } catch {
            // Decoding errors can quote the data they failed on.
            throw CredentialError.unreadableAccount
        }
    }

    /// The account as JSON, the form it is stored in.
    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    public var credential: HTTPCredential { HTTPCredential(username: username, secret: accessToken) }

    /// The user name a token is sent with: `x-access-token` for github.com, `oauth2` for gitlab.com, otherwise
    /// the user name in the remote's address, or nil when it has none.
    public static func defaultUsername(host: String, urlUsername: String?) -> String? {
        switch host.lowercased() {
        case "github.com": return "x-access-token"
        case "gitlab.com": return "oauth2"
        default:
            guard let urlUsername, !urlUsername.isEmpty else { return nil }
            return urlUsername
        }
    }
}

extension StoredAccount: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String {
        "StoredAccount(\(host), \(kind.rawValue), \(username), \(Redactor.placeholder))"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "host": host, "kind": kind, "username": username, "accessToken": Redactor.placeholder,
                "accessExpiry": accessExpiry as Any, "refreshToken": Redactor.placeholder,
                "refreshExpiry": refreshExpiry as Any, "login": login as Any,
            ],
            displayStyle: .struct
        )
    }
}
