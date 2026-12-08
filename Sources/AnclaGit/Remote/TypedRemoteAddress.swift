import Foundation

/// An address the user typed for a new remote, checked before anything is written.
public enum TypedRemoteAddress: Equatable, Sendable {
    /// Nothing but spaces.
    case empty
    /// An HTTPS address with a host and a repository path, without user information, query or fragment.
    case https(URL)
    /// An SSH, plain HTTP or git protocol address. `suggestion` is the HTTPS address of the same repository when
    /// it is known (SSH addresses on GitHub).
    case notHTTPS(suggestion: URL?)
    /// Not a remote address.
    case invalid

    /// Reads `text`, ignoring spaces and line breaks around it. A user name or password written in an HTTPS
    /// address is dropped: credentials are asked for separately and never written into the address.
    public init(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            self = .empty
            return
        }
        switch RemoteURL(trimmed) {
        case .https(let url, _):
            let path = url.path.split(separator: "/")
            guard !path.isEmpty, url.query == nil, url.fragment == nil,
                  var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            else {
                self = .invalid
                return
            }
            parts.user = nil
            parts.password = nil
            guard let clean = parts.url else {
                self = .invalid
                return
            }
            self = .https(clean)
        case .ssh(let host, let path):
            self = .notHTTPS(suggestion: RemoteURL.ssh(host: host, path: path).httpsAlternative)
        case .insecureHTTP, .gitProtocol:
            self = .notHTTPS(suggestion: nil)
        case .local, .unknown:
            self = .invalid
        }
    }

    /// The address to add; nil unless it is a usable HTTPS one.
    public var url: URL? {
        if case .https(let url) = self { url } else { nil }
    }
}
