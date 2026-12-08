import Foundation

/// The smart HTTP client of every HTTPS remote, on the system's URL loading: TLS, certificate trust and proxies are
/// the system's. Nothing is kept between requests: no cookies, no cache, no stored credentials.
public final class URLSessionSmartHTTPClient: SmartHTTPClient, @unchecked Sendable {
    /// Servers that speak the smart protocol only to clients whose agent starts with `git/`.
    static let userAgent = "git/2.0 (ancla)"

    private let session: URLSession
    private let delegate: SessionDelegate
    /// The dispatch queue under the session's delegate queue, held here because `OperationQueue` does not
    /// promise to keep it alive.
    private let callbackQueue: DispatchQueue
    /// How long a request waits for its head and between pieces of its body.
    let requestTimeout: TimeInterval
    let bufferLimit: Int

    /// `configuration` replaces the default ephemeral one; tests pass one with their own protocol classes. Its
    /// cookie, cache and credential settings are overridden. A response stops receiving while more than
    /// `bufferLimit` bytes wait to be read.
    public init(configuration: URLSessionConfiguration? = nil, requestTimeout: TimeInterval = 30, resourceTimeout: TimeInterval = 600, bufferLimit: Int = 8 << 20) {
        let configuration = configuration ?? URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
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
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        // A queue of its own: the callers block their threads while they wait for these callbacks, and a queue
        // drawn from the system's width-limited pools could wait behind them.
        let callbacks = DispatchQueue(label: "ancla.smart-http")
        queue.underlyingQueue = callbacks
        callbackQueue = callbacks
        delegate = SessionDelegate()
        session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: queue)
        self.requestTimeout = requestTimeout
        self.bufferLimit = bufferLimit
    }

    deinit { session.invalidateAndCancel() }

    public func send(_ request: SmartHTTPRequest, credential: HTTPCredential?, cancellation: CancellationFlag) throws -> any SmartHTTPResponse {
        guard request.url.scheme?.lowercased() == "https", let host = request.url.host, !host.isEmpty,
              request.url.user == nil, request.url.password == nil
        else {
            throw GitError(kind: .unsupportedRemote, message: "Only HTTPS addresses can be synced.")
        }
        if cancellation.isCancelled { throw GitError.cancelled }
        var urlRequest = URLRequest(url: request.url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpShouldHandleCookies = false
        for (name, value) in request.headers where name.caseInsensitiveCompare("Authorization") != .orderedSame {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if let credential {
            urlRequest.setValue(credential.basicAuthorization, forHTTPHeaderField: "Authorization")
        }
        urlRequest.httpBody = request.body
        let task = session.dataTask(with: urlRequest)
        let response = StreamedResponse(
            task: task, cancellation: cancellation, idleLimit: requestTimeout + 5, bufferLimit: bufferLimit, secret: credential?.secret
        )
        delegate.register(response, for: task, method: request.method)
        task.resume()
        try response.waitForHead()
        return response
    }

    /// How a challenge is answered: the system checks server certificates and signs in to proxies as it is set up
    /// to; every other request for credentials is declined, since the only credential sent to a remote is the
    /// `Authorization` header set on the request.
    static func disposition(for method: String, isProxy: Bool = false) -> URLSession.AuthChallengeDisposition {
        isProxy || method == NSURLAuthenticationMethodServerTrust ? .performDefaultHandling : .rejectProtectionSpace
    }

    /// Whether two addresses have the same scheme, host and port (the scheme's default when none is written).
    static func sameOrigin(_ first: URL, _ second: URL) -> Bool {
        func origin(_ url: URL) -> (String, String, Int)? {
            guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased() else { return nil }
            let port = url.port ?? (scheme == "https" ? 443 : scheme == "http" ? 80 : -1)
            return (scheme, host, port)
        }
        guard let first = origin(first), let second = origin(second) else { return false }
        return first == second
    }

    /// Whether a redirect from `original` to `proposed` is followed: only for GET, only to HTTPS, only on the same
    /// host or from github.com to one of its subdomains.
    static func allowsRedirect(from original: URL, to proposed: URL, method: SmartHTTPRequest.Method) -> Bool {
        guard method == .get, proposed.scheme?.lowercased() == "https", proposed.user == nil, proposed.password == nil,
              let from = original.host?.lowercased(), let to = proposed.host?.lowercased(), !to.isEmpty
        else { return false }
        if from == to { return true }
        return from == "github.com" && to.hasSuffix(".github.com")
    }
}

/// Feeds each task's events to its response.
private final class SessionDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private struct Entry {
        let response: StreamedResponse
        let method: SmartHTTPRequest.Method
    }

    private let lock = NSLock()
    private var entries: [Int: Entry] = [:]

    func register(_ response: StreamedResponse, for task: URLSessionTask, method: SmartHTTPRequest.Method) {
        lock.withLock { entries[task.taskIdentifier] = Entry(response: response, method: method) }
    }

    private func entry(_ task: URLSessionTask) -> Entry? {
        lock.withLock { entries[task.taskIdentifier] }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let entry = entry(task), let original = task.originalRequest?.url, let proposed = request.url,
              URLSessionSmartHTTPClient.allowsRedirect(from: original, to: proposed, method: entry.method)
        else {
            completionHandler(nil)
            return
        }
        var next = request
        // The `Authorization` header goes only to the scheme, host and port the request was first sent to.
        if URLSessionSmartHTTPClient.sameOrigin(original, proposed) {
            next.setValue(task.originalRequest?.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
        } else {
            next.setValue(nil, forHTTPHeaderField: "Authorization")
        }
        completionHandler(next)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        completionHandler(URLSessionSmartHTTPClient.disposition(for: space.authenticationMethod, isProxy: space.isProxy()), nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        entry(task)?.response.sentBody()
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        entry(dataTask)?.response.receive(head: response)
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        entry(dataTask)?.response.receive(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let removed = lock.withLock { entries.removeValue(forKey: task.taskIdentifier) }
        removed?.response.finish(error, response: task.response)
    }
}

/// A response whose body arrives from the session's delegate queue and is read on the caller's thread.
final class StreamedResponse: SmartHTTPResponse, @unchecked Sendable {
    private let condition = NSCondition()
    private let task: URLSessionTask
    private let cancellation: CancellationFlag
    /// How long a wait may go without any sign of progress (body bytes sent, head or body bytes received).
    private let idleLimit: TimeInterval
    private let bufferLimit: Int
    private let secret: String?

    private var head: HTTPURLResponse?
    private var chunks: [Data] = []
    private var offset = 0
    /// Bytes received and not read yet.
    private var buffered = 0
    private var suspended = false
    /// The most bytes ever waiting to be read, and the largest piece received; for tests.
    private(set) var mostBuffered = 0
    private(set) var largestChunk = 0
    private var finished = false
    private var failure: GitError?
    private var lastActivity = Date()

    init(task: URLSessionTask, cancellation: CancellationFlag, idleLimit: TimeInterval, bufferLimit: Int = 8 << 20, secret: String?) {
        self.task = task
        self.cancellation = cancellation
        self.idleLimit = idleLimit
        self.bufferLimit = bufferLimit
        self.secret = secret
    }

    var status: Int { condition.withLock { head?.statusCode ?? 0 } }

    var headers: [String: String] {
        condition.withLock {
            var result: [String: String] = [:]
            for (name, value) in head?.allHeaderFields ?? [:] {
                if let name = name as? String, let value = value as? String { result[name] = value }
            }
            return result
        }
    }

    var url: URL? { condition.withLock { head?.url } }

    func receive(head response: URLResponse) {
        condition.withLock {
            head = response as? HTTPURLResponse
            lastActivity = Date()
            condition.broadcast()
        }
    }

    /// Body bytes went out: the request is still moving, though no answer has come yet.
    func sentBody() {
        condition.withLock { lastActivity = Date() }
    }

    func receive(_ data: Data) {
        condition.withLock {
            chunks.append(data)
            buffered += data.count
            mostBuffered = max(mostBuffered, buffered)
            largestChunk = max(largestChunk, data.count)
            lastActivity = Date()
            // The reader is behind: stop receiving until it catches up, so memory stays bounded.
            if buffered > bufferLimit, !suspended {
                suspended = true
                task.suspend()
            }
            condition.broadcast()
        }
    }

    func finish(_ error: (any Error)?, response: URLResponse?) {
        condition.withLock {
            if head == nil, error == nil, let response = response as? HTTPURLResponse { head = response }
            if let error { failure = failure ?? classify(error) }
            finished = true
            condition.broadcast()
        }
    }

    /// Blocks until the response head arrives or the request fails.
    func waitForHead() throws {
        try wait { self.head != nil || self.finished }
        try condition.withLock {
            if head == nil {
                throw failure ?? GitError(kind: .network, message: "The remote closed the connection without answering.")
            }
        }
    }

    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        guard buffer.count > 0 else { return 0 }
        try wait { !self.chunks.isEmpty || self.finished }
        return try condition.withLock {
            if chunks.isEmpty {
                if let failure { throw failure }
                return 0
            }
            var copied = 0
            while copied < buffer.count, let first = chunks.first {
                let available = first.count - offset
                let count = min(available, buffer.count - copied)
                first.withUnsafeBytes { bytes in
                    let start = bytes.baseAddress!.advanced(by: offset)
                    buffer.baseAddress!.advanced(by: copied).copyMemory(from: start, byteCount: count)
                }
                copied += count
                offset += count
                buffered -= count
                if offset == first.count {
                    chunks.removeFirst()
                    offset = 0
                }
            }
            if suspended, buffered <= bufferLimit / 2 {
                suspended = false
                lastActivity = Date()
                task.resume()
            }
            return copied
        }
    }

    func cancel() {
        task.cancel()
    }

    /// Waits until `ready` holds (read under the lock), checking the cancellation flag and the idle time
    /// regularly. Cancels the task when the flag is set or nothing moved for longer than `idleLimit`.
    private func wait(until ready: @escaping () -> Bool) throws {
        condition.lock()
        defer { condition.unlock() }
        while !ready() {
            if cancellation.isCancelled {
                task.cancel()
                throw GitError.cancelled
            }
            // The session times out first; this only guards against a session that never reports.
            if Date().timeIntervalSince(lastActivity) > idleLimit {
                task.cancel()
                throw GitError(kind: .timeout, message: "The remote stopped answering.")
            }
            condition.wait(until: Date(timeIntervalSinceNow: 0.05))
        }
        if cancellation.isCancelled {
            task.cancel()
            throw GitError.cancelled
        }
    }

    private func classify(_ error: any Error) -> GitError {
        let host = task.originalRequest?.url?.host ?? "the remote"
        guard let urlError = error as? URLError else {
            return GitError(kind: .network, message: Redactor.redact("The connection to \(host) failed.", secrets: secret.map { [$0] } ?? []))
        }
        switch urlError.code {
        case .cancelled:
            return GitError.cancelled
        case .timedOut:
            return GitError(kind: .timeout, message: "The connection to \(host) timed out.")
        default:
            let reason = Redactor.redact(urlError.localizedDescription, secrets: secret.map { [$0] } ?? [])
            return GitError(kind: .network, message: "The connection to \(host) failed: \(reason)")
        }
    }
}
