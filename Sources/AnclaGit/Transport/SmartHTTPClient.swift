import Foundation

/// One request of git's smart HTTP protocol.
public struct SmartHTTPRequest: Sendable {
    public enum Method: String, Sendable { case get = "GET", post = "POST" }

    public var method: Method
    public var url: URL
    /// Content-Type, Accept and similar headers. Authorization is never set here: the client adds it from the
    /// credential it is given.
    public var headers: [String: String]
    public var body: Data?

    public init(method: Method, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method
        self.url = url
        self.headers = headers
        self.body = body
    }
}

/// A response whose head has arrived and whose body is read as it comes.
public protocol SmartHTTPResponse: AnyObject, Sendable {
    var status: Int { get }
    var headers: [String: String] { get }
    /// The address that answered, after any redirect the client followed.
    var url: URL? { get }
    /// Blocks until bytes arrive; returns 0 at the end. Throws `GitError` (`.network`, `.timeout`, `.cancelled`).
    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int
    func cancel()
}

/// The network path of every remote operation.
public protocol SmartHTTPClient: Sendable {
    /// Sends the request with `credential` as Basic authorization when given, following redirects only for GET,
    /// only to https, and only on the same host or from github.com to one of its subdomains; the credential never
    /// goes to another host. Blocks until the response head arrives.
    func send(_ request: SmartHTTPRequest, credential: HTTPCredential?, cancellation: CancellationFlag) throws -> any SmartHTTPResponse
}

/// A flag another thread sets to stop a running operation at its next progress report or read.
public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    public init() {}

    public func cancel() {
        lock.withLock { cancelled = true }
    }

    public var isCancelled: Bool {
        lock.withLock { cancelled }
    }
}

/// What the network side of an operation needs. Remotes that are local paths ignore it.
public struct TransportContext: Sendable {
    public var client: any SmartHTTPClient
    /// The credential for a host, asked with the host (lowercase) of the address the library connects to. Its
    /// answer is sent only to that host; nil sends requests without one.
    public var credentials: @Sendable (_ host: String) throws -> HTTPCredential?
    public var cancellation: CancellationFlag

    public init(
        client: any SmartHTTPClient,
        credentials: @escaping @Sendable (_ host: String) throws -> HTTPCredential? = { _ in nil },
        cancellation: CancellationFlag = CancellationFlag()
    ) {
        self.client = client
        self.credentials = credentials
        self.cancellation = cancellation
    }

    /// A context that offers `credential` to `host` only.
    public init(client: any SmartHTTPClient, credential: HTTPCredential, for host: String, cancellation: CancellationFlag = CancellationFlag()) {
        let host = host.lowercased()
        self.init(client: client, credentials: { $0 == host ? credential : nil }, cancellation: cancellation)
    }
}
