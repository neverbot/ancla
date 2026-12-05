import Foundation

/// A user name and a secret (token or password) for an HTTPS remote. Its descriptions never show the secret.
public struct HTTPCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let username: String
    public let secret: String

    public init(username: String, secret: String) {
        self.username = username
        self.secret = secret
    }

    public var description: String { "HTTPCredential(\(username), \(Redactor.placeholder))" }
    public var debugDescription: String { description }

    /// The value of an `Authorization` header carrying this credential.
    var basicAuthorization: String {
        "Basic " + Data("\(username):\(secret)".utf8).base64EncodedString()
    }
}
