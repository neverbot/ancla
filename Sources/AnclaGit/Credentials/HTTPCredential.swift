import Foundation

/// A user name and a secret (token or password) for an HTTPS remote. Its descriptions and its mirror never show
/// the secret.
public struct HTTPCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public let username: String
    public let secret: String

    public init(username: String, secret: String) {
        self.username = username
        self.secret = secret
    }

    public var description: String { "HTTPCredential(\(username), \(Redactor.placeholder))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["username": username, "secret": Redactor.placeholder], displayStyle: .struct)
    }

    /// The value of an `Authorization` header carrying this credential.
    var basicAuthorization: String {
        "Basic " + Data("\(username):\(secret)".utf8).base64EncodedString()
    }
}
