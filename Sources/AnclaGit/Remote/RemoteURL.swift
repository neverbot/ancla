import CLibgit2
import Foundation

/// A remote's address, classified by how it would be reached. No case holds a password or a token: credentials
/// written into the address are dropped while it is read, and an address that cannot be classified keeps only a
/// redacted copy of its text.
public enum RemoteURL: Equatable, Sendable {
    /// Host and path, without user information; the user name written in the address, unless it looks like a
    /// token.
    case https(URL, username: String? = nil)
    case insecureHTTP(URL, username: String? = nil)
    /// `ssh://`, `git+ssh://`, `ssh+git://` and the scp-like `user@host:path`; the host in lowercase and the path
    /// as written.
    case ssh(host: String, path: String)
    /// `git://`.
    case gitProtocol(host: String)
    /// A path or a `file://` address.
    case local(String)
    case unknown(String)

    public init(_ string: String) {
        self = Self.parse(string)
    }

    /// For an SSH address on github.com, the HTTPS address of the same repository.
    public var httpsAlternative: URL? {
        guard case .ssh(let host, let path) = self, Self.gitHubSSHHosts.contains(host) else { return nil }
        let trimmed = path.drop { $0 == "/" }
        let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard parts.count == 2,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && $0.unicodeScalars.allSatisfy(allowed.contains) })
        else { return nil }
        return URL(string: "https://github.com/\(parts[0])/\(parts[1])")
    }

    /// The user name written in the URL (`https://name@host/…`), used as the token sheet's default.
    public var username: String? {
        switch self {
        case .https(_, let username), .insecureHTTP(_, let username): username
        default: nil
        }
    }

    /// The hosts GitHub accepts SSH connections on.
    private static let gitHubSSHHosts: Set<String> = ["github.com", "ssh.github.com"]

    private static func parse(_ string: String) -> RemoteURL {
        if let separator = string.range(of: "://"), isScheme(string[..<separator.lowerBound]) {
            return parseURL(string, scheme: string[..<separator.lowerBound].lowercased(), rest: string[separator.upperBound...])
        }
        if string.isEmpty || string.range(of: #"^[A-Za-z]:[\\/]"#, options: .regularExpression) != nil {
            return .unknown(redacted(string))
        }
        if let colon = scpColon(in: string) {
            var hostPart = String(string[..<colon]).filter { $0 != "[" && $0 != "]" }
            if let at = hostPart.lastIndex(of: "@") { hostPart = String(hostPart[hostPart.index(after: at)...]) }
            let path = String(string[string.index(after: colon)...])
            // A colon followed by `password@` is user information, not a host and path.
            let beforeSlash = path.prefix { $0 != "/" }
            guard !hostPart.isEmpty, !path.isEmpty, !beforeSlash.contains("@") else { return .unknown(redacted(string)) }
            return .ssh(host: hostPart.lowercased(), path: path)
        }
        return .local(string)
    }

    private static func parseURL(_ string: String, scheme: String, rest: Substring) -> RemoteURL {
        let authorityEnd = rest.firstIndex { "/?#".contains($0) } ?? rest.endIndex
        let authority = rest[..<authorityEnd]
        let tail = rest[authorityEnd...]
        var userinfo: Substring?
        var hostAndPort = authority
        // Up to the last `@`, so a raw `@` inside a password stays out of the host.
        if let at = authority.lastIndex(of: "@") {
            userinfo = authority[..<at]
            hostAndPort = authority[authority.index(after: at)...]
        }
        // Host names compare without regard to case; a lowercase one makes host checks plain string comparisons.
        hostAndPort = Substring(hostAndPort.lowercased())
        switch scheme {
        case "https", "http":
            guard !hostAndPort.isEmpty, let url = URL(string: "\(scheme)://\(hostAndPort)\(tail)"), let host = url.host, !host.isEmpty
            else { return .unknown(redacted(string)) }
            let name = userName(in: userinfo)
            return scheme == "https" ? .https(url, username: name) : .insecureHTTP(url, username: name)
        case "ssh", "git+ssh", "ssh+git":
            guard let host = host(of: hostAndPort) else { return .unknown(redacted(string)) }
            return .ssh(host: host, path: String(tail))
        case "git":
            guard let host = host(of: hostAndPort) else { return .unknown(redacted(string)) }
            return .gitProtocol(host: host)
        case "file":
            guard userinfo == nil, hostAndPort.isEmpty || hostAndPort.lowercased() == "localhost",
                  let url = URL(string: string), url.isFileURL, !url.path.isEmpty
            else { return .unknown(redacted(string)) }
            return .local(url.path)
        default:
            return .unknown(redacted(string))
        }
    }

    private static func isScheme(_ text: Substring) -> Bool {
        text.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*$"#, options: .regularExpression) != nil
    }

    /// The colon that separates host and path in `user@host:path`: the first one outside brackets, when no slash
    /// comes before it.
    private static func scpColon(in string: String) -> String.Index? {
        var depth = 0
        for index in string.indices {
            switch string[index] {
            case "[": depth += 1
            case "]": depth = max(0, depth - 1)
            case "/": if depth == 0 { return nil }
            case ":": if depth == 0 { return index }
            default: break
            }
        }
        return nil
    }

    /// The host of `host`, `host:port` or `[host]:port`, in lowercase; nil when empty.
    private static func host(of hostAndPort: Substring) -> String? {
        let host: Substring
        if hostAndPort.hasPrefix("["), let close = hostAndPort.firstIndex(of: "]") {
            host = hostAndPort[hostAndPort.index(after: hostAndPort.startIndex)..<close]
        } else {
            host = hostAndPort.prefix { $0 != ":" }
        }
        return host.isEmpty ? nil : host.lowercased()
    }

    /// The user name in `user` or `user:password`, percent-decoded. Nil when there is none or when it looks like a
    /// token, which some hosts accept in place of a user name.
    private static func userName(in userinfo: Substring?) -> String? {
        guard let userinfo else { return nil }
        let raw = String(userinfo.prefix { $0 != ":" })
        let name = raw.removingPercentEncoding ?? raw
        guard !name.isEmpty, !looksLikeToken(name) else { return nil }
        return name
    }

    private static func looksLikeToken(_ text: String) -> Bool {
        if Redactor.redact(text) != text { return true }
        let tokenCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        return text.count >= 32 && text.unicodeScalars.allSatisfy(tokenCharacters.contains)
    }

    /// The text with any user information removed.
    private static func redacted(_ text: String) -> String {
        if !text.contains("://"), let at = text.lastIndex(of: "@") {
            return Redactor.placeholder + text[at...]
        }
        return Redactor.redact(text)
    }
}

/// The remote a branch syncs with.
public struct RemoteInfo: Equatable, Sendable {
    /// The remote's name, such as `origin`.
    public let name: String
    public let url: RemoteURL
    /// The `pushurl` when one is set, otherwise `url`.
    public let pushURL: RemoteURL
    /// The branch on the remote: the upstream's, otherwise the local branch's name.
    public let remoteBranch: String
    public let hasUpstream: Bool
    /// `remote.<name>.pushurl` is set, even to the same address as `url`: changing `url` leaves it as it is.
    public let hasSeparatePushURL: Bool

    public init(
        name: String, url: RemoteURL, pushURL: RemoteURL, remoteBranch: String, hasUpstream: Bool,
        hasSeparatePushURL: Bool = false
    ) {
        self.name = name
        self.url = url
        self.pushURL = pushURL
        self.remoteBranch = remoteBranch
        self.hasUpstream = hasUpstream
        self.hasSeparatePushURL = hasSeparatePushURL
    }
}

extension GitRepository {
    /// The remote the current branch syncs with: its upstream's remote, else "origin", else the only remote. Nil
    /// when there is no remote, when several remotes leave the choice open, or when HEAD is detached.
    public func remoteInfo() throws -> RemoteInfo? {
        guard let branch = headBranch else { return nil }
        let names = try remoteNames()
        let chosen: String
        var remoteBranch = branch
        var hasUpstream = false
        if let upstream = upstream(of: branch), names.contains(upstream.remote) {
            chosen = upstream.remote
            remoteBranch = upstream.branch
            hasUpstream = true
        } else if names.contains("origin") {
            chosen = "origin"
        } else if names.count == 1 {
            chosen = names[0]
        } else {
            return nil
        }
        var remote: OpaquePointer?
        try GitError.call { git_remote_lookup(&remote, pointer, chosen) }
        defer { git_remote_free(remote) }
        // Both addresses come back with `insteadOf` and `pushInsteadOf` applied: what the library connects to.
        guard let address = git_remote_url(remote).map({ String(cString: $0) }) else { return nil }
        let url = RemoteURL(address)
        let pushURL = git_remote_pushurl(remote).map { RemoteURL(String(cString: $0)) } ?? url
        let hasSeparatePushURL = !((try? configString("remote.\(chosen).pushurl")) ?? nil ?? "").isEmpty
        return RemoteInfo(
            name: chosen, url: url, pushURL: pushURL, remoteBranch: remoteBranch, hasUpstream: hasUpstream,
            hasSeparatePushURL: hasSeparatePushURL)
    }

    /// Rewrites the remote's URL in `.git/config`; used only after the user asks for it. Takes only an HTTPS address
    /// without a user name or password, only for a remote that exists, and only when the repository's `insteadOf`
    /// and `pushInsteadOf` settings leave it an HTTPS address; otherwise throws and writes nothing.
    public func setRemoteURL(_ name: String, to url: URL) throws {
        let address = url.absoluteString
        guard url.user == nil, url.password == nil, case .https(_, username: nil) = RemoteURL(address) else {
            throw GitError(kind: .unsupportedRemote, message: "Only an HTTPS address without a user name or password can be set.")
        }
        var remote: OpaquePointer?
        try GitError.call { git_remote_lookup(&remote, pointer, name) }
        let hasPushURL = !((try? configString("remote.\(name).pushurl")) ?? nil ?? "").isEmpty
        git_remote_free(remote)
        try requireHTTPSAfterRewriting(address, checkingPushURL: !hasPushURL)
        try GitError.call { git_remote_set_url(pointer, name, address) }
    }

    /// Adds a remote named `name` with the HTTPS address `url`, for a branch that has none; used only after the user
    /// asks for it. Takes only an HTTPS address without a user name or password, only while the repository has no
    /// remote and HEAD names a branch, and only when the repository's `insteadOf` and `pushInsteadOf` settings leave
    /// it an HTTPS address; otherwise throws and writes nothing. The branch's upstream is set by its first push.
    public func addRemote(_ name: String = "origin", url: URL) throws {
        let address = url.absoluteString
        guard url.user == nil, url.password == nil, case .https(_, username: nil) = RemoteURL(address) else {
            throw GitError(kind: .unsupportedRemote, message: "Only an HTTPS address without a user name or password can be added.")
        }
        guard canAddRemote else {
            throw GitError(kind: .exists, message: "The repository already has a remote, or HEAD names no branch.")
        }
        try requireHTTPSAfterRewriting(address, checkingPushURL: true)
        var remote: OpaquePointer?
        try GitError.call { git_remote_create(&remote, pointer, name, address) }
        git_remote_free(remote)
    }

    /// Throws `.unsupportedRemote` when the repository's address rewriting turns `address` (or, when asked, its push
    /// address) into one that is not HTTPS.
    private func requireHTTPSAfterRewriting(_ address: String, checkingPushURL: Bool) throws {
        // An anonymous remote gets the same address rewriting a configured one does.
        var probe: OpaquePointer?
        try GitError.call { git_remote_create_anonymous(&probe, pointer, address) }
        defer { git_remote_free(probe) }
        let fetchURL = git_remote_url(probe).map { RemoteURL(String(cString: $0)) }
        let pushURL = checkingPushURL ? git_remote_pushurl(probe).map { RemoteURL(String(cString: $0)) } : nil
        for effective in [fetchURL, pushURL].compactMap({ $0 }) {
            guard case .https = effective else {
                throw GitError(
                    kind: .unsupportedRemote,
                    message: "This repository's settings rewrite the HTTPS address to one that is not HTTPS."
                )
            }
        }
    }

    func remoteNames() throws -> [String] {
        var names = git_strarray()
        try GitError.call { git_remote_list(&names, pointer) }
        defer { git_strarray_dispose(&names) }
        return (0..<names.count).compactMap { names.strings[$0].map { String(cString: $0) } }
    }

    /// `branch.<name>.remote` and the branch named by `branch.<name>.merge`; nil unless both are set and the merge
    /// setting names a branch.
    private func upstream(of branch: String) -> (remote: String, branch: String)? {
        let prefix = "refs/heads/"
        guard let remote = try? configString("branch.\(branch).remote"), !remote.isEmpty,
              let merge = try? configString("branch.\(branch).merge"), merge.hasPrefix(prefix), merge.count > prefix.count
        else { return nil }
        return (remote, String(merge.dropFirst(prefix.count)))
    }
}
