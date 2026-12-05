import Foundation

/// The HTTP requests of GitHub sign-in.
public protocol FormPoster: Sendable {
    /// POSTs `form` (application/x-www-form-urlencoded) with Accept: application/json; returns status and body.
    func post(_ url: URL, form: [String: String]) async throws -> (Int, Data)
    /// GETs `url` from GitHub's API with `bearer` as the token; returns status and body.
    func get(_ url: URL, bearer: String) async throws -> (Int, Data)
}

/// The requests of GitHub sign-in on the system's URL loading. Nothing is kept between requests, redirects are
/// never followed (so a token never travels to another address), and only HTTPS is used.
public final class URLSessionFormPoster: FormPoster, @unchecked Sendable {
    /// Larger answers are refused: GitHub's answers to these requests are a few hundred bytes.
    static let responseLimit = 1 << 20
    static let userAgent = "ancla"

    private let session: URLSession
    /// The only host a bearer token is sent to.
    let apiHost: String

    /// `configuration` replaces the default ephemeral one; tests pass one with their own protocol classes. Its
    /// cookie, cache and credential settings are overridden.
    public convenience init(configuration: URLSessionConfiguration? = nil) {
        self.init(configuration: configuration, apiHost: "api.github.com")
    }

    init(configuration: URLSessionConfiguration?, apiHost: String) {
        self.apiHost = apiHost
        let configuration = configuration ?? URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 60
        configuration.waitsForConnectivity = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        var headers = configuration.httpAdditionalHeaders ?? [:]
        headers["User-Agent"] = Self.userAgent
        configuration.httpAdditionalHeaders = headers
        session = URLSession(configuration: configuration, delegate: RedirectRefusal(), delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    public func post(_ url: URL, form: [String: String]) async throws -> (Int, Data) {
        var request = try Self.request(url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(Self.encode(form).utf8)
        return try await send(request)
    }

    /// Refuses any host but GitHub's API, so the token never goes anywhere else.
    public func get(_ url: URL, bearer: String) async throws -> (Int, Data) {
        guard url.host?.lowercased() == apiHost, url.port == nil else {
            throw DeviceFlowError.unexpected("Tokens are sent only to GitHub's API.")
        }
        var request = try Self.request(url)
        request.httpMethod = "GET"
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    private static func request(_ url: URL) throws -> URLRequest {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil else {
            throw DeviceFlowError.unexpected("Only HTTPS addresses are used to sign in.")
        }
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        return request
    }

    private func send(_ request: URLRequest) async throws -> (Int, Data) {
        let tooLarge = DeviceFlowError.unexpected("GitHub's answer was too large.")
        var data = Data()
        let response: URLResponse
        do {
            let (bytes, head) = try await session.bytes(for: request)
            response = head
            if head.expectedContentLength > Int64(Self.responseLimit) {
                bytes.task.cancel()
                throw tooLarge
            }
            for try await byte in bytes {
                data.append(byte)
                if data.count > Self.responseLimit {
                    bytes.task.cancel()
                    throw tooLarge
                }
            }
        } catch let error as DeviceFlowError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The system's errors can quote the address; none of them is shown.
            throw DeviceFlowError.network
        }
        guard let http = response as? HTTPURLResponse else { throw DeviceFlowError.network }
        guard data.count <= Self.responseLimit else { throw tooLarge }
        return (http.statusCode, data)
    }

    /// The form as `application/x-www-form-urlencoded`, keys sorted, everything but unreserved characters encoded.
    static func encode(_ form: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
        }
        return form.sorted { $0.key < $1.key }.map { "\(escape($0.key))=\(escape($0.value))" }.joined(separator: "&")
    }
}

private final class RedirectRefusal: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// A code the user types on GitHub to approve the sign-in. Its descriptions and its mirror never show
/// `deviceCode`.
public struct DeviceCode: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// The code the app polls with; never shown, never logged.
    public let deviceCode: String
    /// The code the user types.
    public let userCode: String
    /// The page where the user types it.
    public let verificationURL: URL
    public let expiresAt: Date
    /// How long to wait between polls.
    public let interval: Duration

    public init(deviceCode: String, userCode: String, verificationURL: URL, expiresAt: Date, interval: Duration) {
        self.deviceCode = deviceCode
        self.userCode = userCode
        self.verificationURL = verificationURL
        self.expiresAt = expiresAt
        self.interval = interval
    }

    public var description: String { "DeviceCode(\(userCode), \(verificationURL.absoluteString), \(Redactor.placeholder))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(
            self,
            children: [
                "deviceCode": Redactor.placeholder, "userCode": userCode, "verificationURL": verificationURL,
                "expiresAt": expiresAt, "interval": interval,
            ],
            displayStyle: .struct
        )
    }
}

/// Why GitHub sign-in or a request to GitHub's API failed. Messages never quote what GitHub sent.
public enum DeviceFlowError: Error, Equatable, Sendable {
    /// The code expired before the user approved it.
    case expired
    /// The user declined the sign-in.
    case denied
    /// The app does not allow signing in with a device code.
    case disabled
    /// GitHub does not know the app's client ID.
    case badClientID
    /// GitHub refused the access token.
    case tokenRefused
    /// GitHub could not be reached.
    case network
    case unexpected(String)
}

/// Whether the GitHub App can reach a repository for the signed-in user.
public enum GitHubRepositoryAccess: Equatable, Sendable {
    case installed
    /// The user has not installed the app on the repository (or cannot see it), so its token reaches nothing there.
    case notInstalled
}

/// Sign-in to GitHub through the GitHub App's device flow, token renewal, and the account questions the app asks
/// GitHub's API. No client secret is involved: the client ID is public.
public struct GitHubDeviceFlow: Sendable {
    static let deviceCodeURL = URL(string: "https://github.com/login/device/code")!
    static let tokenURL = URL(string: "https://github.com/login/oauth/access_token")!
    static let apiURL = URL(string: "https://api.github.com")!
    static let deviceGrant = "urn:ietf:params:oauth:grant-type:device_code"
    /// Polls that fail to reach GitHub in a row before waiting stops.
    static let networkFailureLimit = 3
    /// Pages read from a paginated list before giving up on it.
    static let pageLimit = 50
    static let pageSize = 100

    public let clientID: String
    private let poster: any FormPoster
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        clientID: String, poster: any FormPoster, now: @Sendable @escaping () -> Date = Date.init,
        sleep: @Sendable @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.clientID = clientID
        self.poster = poster
        self.now = now
        self.sleep = sleep
    }

    public init(app: GitHubApp, poster: any FormPoster = URLSessionFormPoster()) {
        self.init(clientID: app.clientID, poster: poster)
    }

    // MARK: Sign-in

    public func requestCode() async throws -> DeviceCode {
        let (status, data) = try await poster.post(Self.deviceCodeURL, form: ["client_id": clientID])
        let answer = try? Self.decode(DeviceAnswer.self, data)
        if let error = answer?.error { throw Self.signInError(error) }
        guard status == 200 else {
            throw status == 401 || status == 404 ? DeviceFlowError.badClientID : Self.statusError(status)
        }
        guard let answer, let deviceCode = answer.deviceCode, Self.isToken(deviceCode),
              let userCode = answer.userCode, Self.isUserCode(userCode),
              let address = answer.verificationUri, let url = URL(string: address), Self.isGitHubPage(url),
              let expiresIn = answer.expiresIn, expiresIn > 0
        else { throw Self.unreadable }
        let interval = min(max(answer.interval ?? 5, 1), 60)
        return DeviceCode(
            deviceCode: deviceCode, userCode: userCode, verificationURL: url,
            expiresAt: now().addingTimeInterval(TimeInterval(expiresIn)), interval: .seconds(interval)
        )
    }

    /// Polls until the user approves, the code expires, or the task is cancelled. A brief failure to reach GitHub
    /// does not stop the wait.
    public func waitForToken(_ code: DeviceCode) async throws -> StoredAccount {
        var interval = code.interval
        var failures = 0
        let form = ["client_id": clientID, "device_code": code.deviceCode, "grant_type": Self.deviceGrant]
        while true {
            try await sleep(interval)
            try Task.checkCancellation()
            if now() >= code.expiresAt { throw DeviceFlowError.expired }
            let status: Int
            let data: Data
            do {
                (status, data) = try await poster.post(Self.tokenURL, form: form)
                failures = 0
            } catch DeviceFlowError.network where failures + 1 < Self.networkFailureLimit {
                failures += 1
                continue
            }
            let answer = try Self.tokenAnswer(status, data)
            switch answer.error {
            case "authorization_pending":
                continue
            case "slow_down":
                interval = answer.interval.map { .seconds(min(max($0, 1), 120)) } ?? interval + .seconds(5)
                continue
            case let error?:
                throw Self.signInError(error)
            case nil:
                guard status == 200 else { throw Self.statusError(status) }
                return try account(from: answer, previous: nil)
            }
        }
    }

    /// Renews the account's tokens. GitHub retires the old refresh token at once, so the caller stores the
    /// result before using it. `CredentialError.signInAgain` when the refresh token is missing or GitHub refuses it;
    /// the local clock alone never decides that it expired.
    public func refresh(_ account: StoredAccount) async throws -> StoredAccount {
        guard let refreshToken = account.refreshToken, !refreshToken.isEmpty else { throw CredentialError.signInAgain }
        let (status, data) = try await poster.post(
            Self.tokenURL, form: ["client_id": clientID, "grant_type": "refresh_token", "refresh_token": refreshToken]
        )
        let answer = try Self.tokenAnswer(status, data)
        switch answer.error {
        case "bad_refresh_token", "expired_token", "token_expired", "unauthorized_client":
            throw CredentialError.signInAgain
        case let error?:
            throw Self.signInError(error)
        case nil:
            guard status == 200 else { throw Self.statusError(status) }
            return try self.account(from: answer, previous: account)
        }
    }

    // MARK: Account questions

    /// Fills `login` and returns the identity GitHub suggests: name (or login) and the noreply address.
    public func profile(_ account: StoredAccount) async throws -> (StoredAccount, GitIdentity) {
        let user = try await api(UserAnswer.self, path: "/user", account: account)
        guard Self.isLogin(user.login), user.id > 0 else { throw Self.unreadable }
        var filled = account
        filled.login = user.login
        let named = GitIdentity(name: user.name ?? "", email: "\(user.id)+\(user.login)@users.noreply.github.com").trimmed
        let identity = named.isValid ? named : GitIdentity(name: user.login, email: named.email)
        return (filled, identity)
    }

    /// Whether the app is installed on `repository` for the account's user: an installation on the repository's
    /// owner that covers all of the owner's repositories or lists this one.
    public func access(_ account: StoredAccount, to repository: GitHubRepository) async throws -> GitHubRepositoryAccess {
        let installations = try await pages(InstallationsAnswer.self, path: "/user/installations", account: account) { $0.installations }
        let owner = repository.owner.lowercased()
        for installation in installations where installation.account?.login?.lowercased() == owner {
            if installation.repositorySelection == "all" { return .installed }
            let repositories = try await pages(
                RepositoriesAnswer.self, path: "/user/installations/\(installation.id)/repositories", account: account
            ) { $0.repositories }
            if repositories.contains(where: { $0.fullName.lowercased() == repository.fullName.lowercased() }) { return .installed }
        }
        return .notInstalled
    }

    private func pages<Answer: Decodable & Counted, Item>(
        _ type: Answer.Type, path: String, account: StoredAccount, items: (Answer) -> [Item]
    ) async throws -> [Item] {
        var all: [Item] = []
        for page in 1...Self.pageLimit {
            let answer = try await api(type, path: "\(path)?per_page=\(Self.pageSize)&page=\(page)", account: account)
            let found = items(answer)
            all += found
            if found.count < Self.pageSize || all.count >= answer.totalCount { break }
        }
        return all
    }

    private func api<Answer: Decodable>(_ type: Answer.Type, path: String, account: StoredAccount) async throws -> Answer {
        guard let url = URL(string: Self.apiURL.absoluteString + path) else { throw Self.unreadable }
        let (status, data) = try await poster.get(url, bearer: account.accessToken)
        if status == 401 { throw DeviceFlowError.tokenRefused }
        guard status == 200 else { throw Self.statusError(status) }
        return try Self.decode(type, data)
    }

    // MARK: Answers

    private func account(from answer: TokenAnswer, previous: StoredAccount?) throws -> StoredAccount {
        guard let access = answer.accessToken, Self.isToken(access) else { throw Self.unreadable }
        if let refresh = answer.refreshToken, !Self.isToken(refresh) { throw Self.unreadable }
        let moment = now()
        return StoredAccount(
            host: previous?.host ?? "github.com",
            kind: .gitHubApp,
            username: previous?.username ?? "x-access-token",
            accessToken: access,
            accessExpiry: answer.expiresIn.map { moment.addingTimeInterval(TimeInterval($0)) },
            refreshToken: answer.refreshToken,
            refreshExpiry: answer.refreshTokenExpiresIn.map { moment.addingTimeInterval(TimeInterval($0)) },
            login: previous?.login
        )
    }

    private static let unreadable = DeviceFlowError.unexpected("GitHub's answer could not be read.")

    private static func statusError(_ status: Int) -> DeviceFlowError {
        .unexpected("GitHub answered with status \(status).")
    }

    /// The error for an error code GitHub returned. The code is quoted only when it looks like one.
    static func signInError(_ code: String) -> DeviceFlowError {
        switch code {
        case "expired_token", "token_expired": return .expired
        case "access_denied": return .denied
        case "device_flow_disabled": return .disabled
        case "incorrect_client_credentials": return .badClientID
        default:
            let plain = (1...64).contains(code.count) && code.unicodeScalars.allSatisfy { ("a"..."z").contains($0) || $0 == "_" }
            return .unexpected(plain ? "GitHub refused the sign-in (\(code))." : "GitHub refused the sign-in.")
        }
    }

    /// The token endpoint's answer; one that is not JSON is reported by its status.
    private static func tokenAnswer(_ status: Int, _ data: Data) throws -> TokenAnswer {
        do {
            return try decode(TokenAnswer.self, data)
        } catch {
            throw status == 200 ? unreadable : statusError(status)
        }
    }

    private static func decode<Answer: Decodable>(_ type: Answer.Type, _ data: Data) throws -> Answer {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do {
            return try decoder.decode(type, from: data)
        } catch {
            // Decoding errors can quote the data, which may hold a token.
            throw unreadable
        }
    }

    /// Tokens go into headers and forms: printable ASCII without spaces.
    private static func isToken(_ value: String) -> Bool {
        (1...4096).contains(value.utf8.count) && value.unicodeScalars.allSatisfy { $0.value > 0x20 && $0.value < 0x7F }
    }

    private static func isUserCode(_ value: String) -> Bool {
        (1...32).contains(value.count) && value.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }

    private static func isLogin(_ value: String) -> Bool {
        (1...39).contains(value.count) && value.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-") }
    }

    /// The page the user is sent to must be GitHub's own, over HTTPS.
    private static func isGitHubPage(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil, let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".github.com")
    }
}

private struct DeviceAnswer: Decodable {
    var deviceCode: String?
    var userCode: String?
    var verificationUri: String?
    var expiresIn: Int?
    var interval: Int?
    var error: String?
}

private struct TokenAnswer: Decodable {
    var accessToken: String?
    var expiresIn: Int?
    var refreshToken: String?
    var refreshTokenExpiresIn: Int?
    var interval: Int?
    var error: String?
}

private struct UserAnswer: Decodable {
    var login: String
    var id: Int
    var name: String?
}

private protocol Counted {
    var totalCount: Int { get }
}

private struct InstallationsAnswer: Decodable, Counted {
    struct Installation: Decodable {
        struct Account: Decodable { var login: String? }
        var id: Int
        var account: Account?
        var repositorySelection: String?
    }

    var totalCount: Int
    var installations: [Installation]
}

private struct RepositoriesAnswer: Decodable, Counted {
    struct Repository: Decodable { var fullName: String }
    var totalCount: Int
    var repositories: [Repository]
}
