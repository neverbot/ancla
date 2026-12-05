import CLibgit2
import Foundation

// The library speaks the git protocol over streams that this file provides; each stream is one HTTP request of
// git's smart HTTP protocol, sent through the operation's `SmartHTTPClient`. The C structures handed to the library
// are allocated here and mapped to the Swift objects behind them through locked tables, so nothing depends on the
// layout of Swift objects.

/// C pointers handed to the library, mapped to the Swift objects behind them.
private final class Registry<Value: AnyObject>: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UnsafeMutableRawPointer: Value] = [:]

    func insert(_ value: Value, for key: UnsafeMutableRawPointer) {
        lock.withLock { values[key] = value }
    }

    func value(for key: UnsafeMutableRawPointer?) -> Value? {
        guard let key else { return nil }
        return lock.withLock { values[key] }
    }

    @discardableResult
    func remove(_ key: UnsafeMutableRawPointer?) -> Value? {
        guard let key else { return nil }
        return lock.withLock { values.removeValue(forKey: key) }
    }
}

private let subtransports = Registry<HTTPSubtransport>()
private let streams = Registry<HTTPStream>()

extension RemoteOperation {
    /// Makes the library reach the remote through this operation's client. Without it, an HTTPS remote meets the
    /// refusing transport registered at start.
    func installTransport(in callbacks: inout git_remote_callbacks) {
        callbacks.transport = { out, owner, payload in
            guard let operation = RemoteOperation.from(payload) else { return -1 }
            return operation.makeTransport(out, owner: owner)
        }
    }

    private func makeTransport(_ out: UnsafeMutablePointer<UnsafeMutablePointer<git_transport>?>?, owner: OpaquePointer?) -> Int32 {
        // The library reads the definition only while making the transport, which calls `makeSubtransport` at once.
        var definition = git_smart_subtransport_definition(
            callback: makeSubtransport, rpc: 1, param: Unmanaged.passUnretained(self).toOpaque()
        )
        return git_transport_smart(out, owner, &definition)
    }

    /// Records `error` as the reason the library call fails and returns the code the library expects.
    func fail(_ error: any Error) -> Int32 {
        let failure = error as? GitError ?? GitError(kind: .network, message: "The connection to the remote failed.")
        transportError = failure
        git_error_set_str(Int32(GIT_ERROR_NET.rawValue), failure.message)
        return -1
    }
}

private func makeSubtransport(
    _ out: UnsafeMutablePointer<UnsafeMutablePointer<git_smart_subtransport>?>?,
    _ owner: UnsafeMutablePointer<git_transport>?,
    _ param: UnsafeMutableRawPointer?
) -> Int32 {
    guard let out, let operation = RemoteOperation.from(param) else { return -1 }
    let pointer = UnsafeMutablePointer<git_smart_subtransport>.allocate(capacity: 1)
    pointer.initialize(to: git_smart_subtransport(action: subtransportAction, close: subtransportClose, free: subtransportFree))
    subtransports.insert(HTTPSubtransport(operation: operation), for: UnsafeMutableRawPointer(pointer))
    out.pointee = pointer
    return 0
}

private func subtransportAction(
    _ out: UnsafeMutablePointer<UnsafeMutablePointer<git_smart_subtransport_stream>?>?,
    _ transport: UnsafeMutablePointer<git_smart_subtransport>?,
    _ url: UnsafePointer<CChar>?,
    _ service: git_smart_service_t
) -> Int32 {
    guard let out, let url, let subtransport = subtransports.value(for: UnsafeMutableRawPointer(transport)) else { return -1 }
    do {
        let stream = try subtransport.open(String(cString: url), service: service)
        let pointer = UnsafeMutablePointer<git_smart_subtransport_stream>.allocate(capacity: 1)
        pointer.initialize(to: git_smart_subtransport_stream(subtransport: transport, read: streamRead, write: streamWrite, free: streamFree))
        streams.insert(stream, for: UnsafeMutableRawPointer(pointer))
        out.pointee = pointer
        return 0
    } catch {
        return subtransport.operation.fail(error)
    }
}

private func subtransportClose(_ transport: UnsafeMutablePointer<git_smart_subtransport>?) -> Int32 {
    subtransports.value(for: UnsafeMutableRawPointer(transport))?.close()
    return 0
}

private func subtransportFree(_ transport: UnsafeMutablePointer<git_smart_subtransport>?) {
    guard let transport else { return }
    subtransports.remove(UnsafeMutableRawPointer(transport))?.close()
    transport.deinitialize(count: 1)
    transport.deallocate()
}

private func streamRead(
    _ stream: UnsafeMutablePointer<git_smart_subtransport_stream>?,
    _ buffer: UnsafeMutablePointer<CChar>?,
    _ size: Int,
    _ bytesRead: UnsafeMutablePointer<Int>?
) -> Int32 {
    guard let buffer, let bytesRead, let object = streams.value(for: UnsafeMutableRawPointer(stream)) else { return -1 }
    do {
        bytesRead.pointee = try object.read(into: UnsafeMutableRawBufferPointer(start: buffer, count: size))
        return 0
    } catch {
        bytesRead.pointee = 0
        return object.owner.operation.fail(error)
    }
}

private func streamWrite(
    _ stream: UnsafeMutablePointer<git_smart_subtransport_stream>?,
    _ buffer: UnsafePointer<CChar>?,
    _ length: Int
) -> Int32 {
    guard let object = streams.value(for: UnsafeMutableRawPointer(stream)) else { return -1 }
    do {
        try object.write(UnsafeRawBufferPointer(start: buffer, count: buffer == nil ? 0 : length))
        return 0
    } catch {
        return object.owner.operation.fail(error)
    }
}

private func streamFree(_ stream: UnsafeMutablePointer<git_smart_subtransport_stream>?) {
    guard let stream else { return }
    streams.remove(UnsafeMutableRawPointer(stream))?.discard()
    stream.deinitialize(count: 1)
    stream.deallocate()
}

/// An HTTPS remote address as the library hands it over: user information, query and fragment removed, the host
/// in lowercase, the path without a trailing slash.
struct SmartHTTPEndpoint: Equatable {
    let base: URL
    /// The host every request is checked against before a credential goes with it.
    let host: String

    init(_ address: String) throws {
        guard var components = URLComponents(string: address), components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty
        else {
            throw GitError(kind: .unsupportedRemote, message: "Only HTTPS addresses can be synced.")
        }
        components.scheme = "https"
        components.user = nil
        components.password = nil
        components.host = host
        components.query = nil
        components.fragment = nil
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path
        guard let base = components.url else {
            throw GitError(kind: .unsupportedRemote, message: "This remote's address is not one that can be synced.")
        }
        self.base = base
        self.host = host
    }

    /// The address of `service`'s advertisement.
    func advertisement(_ service: String) -> URL {
        Self.url(base, appending: "/info/refs", query: "service=\(service)")
    }

    static func url(_ base: URL, appending path: String, query: String? = nil) -> URL {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        components.percentEncodedPath += path
        components.percentEncodedQuery = query
        return components.url!
    }

    /// The base of the address that answered an advertisement request, after redirects: `url` without its
    /// `/info/refs` and query.
    static func base(answering url: URL) throws -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "https", components.percentEncodedPath.hasSuffix("/info/refs")
        else {
            throw GitError(kind: .network, message: "The remote redirected to an address that is not allowed.")
        }
        components.percentEncodedPath.removeLast("/info/refs".count)
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        return components.url!
    }
}

/// One subtransport of the library: the remote address of one connection and where its requests go.
final class HTTPSubtransport {
    let operation: RemoteOperation
    private var endpoint: SmartHTTPEndpoint?
    /// Where the service requests go: the base of the address that answered the advertisement.
    private var serviceBase: URL?
    private var credential: HTTPCredential??

    init(operation: RemoteOperation) {
        self.operation = operation
    }

    func close() {
        serviceBase = nil
    }

    func open(_ address: String, service: git_smart_service_t) throws -> HTTPStream {
        try operation.checkCancelled()
        let endpoint = try SmartHTTPEndpoint(address)
        if endpoint != self.endpoint {
            self.endpoint = endpoint
            serviceBase = nil
            credential = nil
        }
        switch service {
        case GIT_SERVICE_UPLOADPACK_LS: return HTTPStream(owner: self, request: .advertisement("git-upload-pack"))
        case GIT_SERVICE_UPLOADPACK: return HTTPStream(owner: self, request: .service("git-upload-pack"))
        case GIT_SERVICE_RECEIVEPACK_LS: return HTTPStream(owner: self, request: .advertisement("git-receive-pack"))
        case GIT_SERVICE_RECEIVEPACK: return HTTPStream(owner: self, request: .service("git-receive-pack"))
        default: throw GitError(kind: .network, message: "The git library asked for an unknown service.")
        }
    }

    /// Sends one request and checks the response head; the stream reads the body.
    func send(_ kind: HTTPStream.Request, body: Data) throws -> any SmartHTTPResponse {
        guard let endpoint else { throw GitError(kind: .network, message: "The connection to the remote was closed.") }
        let request: SmartHTTPRequest
        switch kind {
        case .advertisement(let service):
            request = SmartHTTPRequest(method: .get, url: endpoint.advertisement(service))
        case .service(let service):
            let url = SmartHTTPEndpoint.url(serviceBase ?? endpoint.base, appending: "/\(service)")
            request = SmartHTTPRequest(
                method: .post, url: url,
                headers: ["Content-Type": "application/x-\(service)-request", "Accept": "application/x-\(service)-result"],
                body: body
            )
        }
        let credential = try credential(for: request.url, endpoint: endpoint)
        let response = try operation.context.client.send(request, credential: credential, cancellation: operation.context.cancellation)
        do {
            try check(response, for: kind, credential: credential)
            if case .advertisement = kind {
                serviceBase = try SmartHTTPEndpoint.base(answering: response.url ?? request.url)
            }
        } catch {
            response.cancel()
            throw error
        }
        return response
    }

    /// The credential for the remote's host, only when `url` has the remote address's scheme, host and port. The
    /// host asked about is the one in the address the library connects to, never one parsed elsewhere. Looked up
    /// once per connection.
    private func credential(for url: URL, endpoint: SmartHTTPEndpoint) throws -> HTTPCredential? {
        guard URLSessionSmartHTTPClient.sameOrigin(url, endpoint.base) else { return nil }
        if let credential { return credential }
        let found = try operation.context.credentials(endpoint.host)
        credential = .some(found)
        return found
    }

    private func check(_ response: any SmartHTTPResponse, for kind: HTTPStream.Request, credential: HTTPCredential?) throws {
        let status = response.status
        switch status {
        case 200:
            break
        case 401:
            throw GitError(
                kind: .authentication,
                message: credential != nil ? "The remote did not accept the sign-in." : "The remote asks for a sign-in."
            )
        case 403:
            let reason = Self.text(of: response, secret: credential?.secret)
            throw GitError(kind: .authentication, message: "The remote refused access" + (reason.isEmpty ? "." : ": \(reason)"))
        case 404:
            throw GitError(kind: .remoteNotFound, message: "The remote repository was not found.")
        case 300..<400:
            throw GitError(kind: .network, message: "The remote redirected to an address that is not allowed.")
        default:
            throw GitError(kind: .network, message: "The remote answered with HTTP status \(status).")
        }
        let type = response.headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value ?? ""
        let mediaType = type.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        switch kind {
        case .advertisement(let service):
            guard mediaType == "application/x-\(service)-advertisement" else {
                throw GitError(kind: .network, message: "This address does not answer as a git repository.")
            }
        case .service(let service):
            guard mediaType == "application/x-\(service)-result" else {
                throw GitError(kind: .network, message: "The remote answered in a form git does not use.")
            }
        }
    }
}

extension HTTPSubtransport {
    /// The first line of a short error answer, without secrets; empty when there is none.
    static func text(of response: any SmartHTTPResponse, secret: String?) -> String {
        var bytes = [UInt8](repeating: 0, count: 512)
        let count = (try? bytes.withUnsafeMutableBytes { try response.read(into: $0) }) ?? 0
        let text = String(decoding: bytes[0..<count], as: UTF8.self)
        let line = text.split(separator: "\n").first.map(String.init) ?? ""
        // Control characters (terminal escapes, carriage returns, NUL) never reach a message shown to the user.
        let printable = String(String.UnicodeScalarView(line.unicodeScalars.filter { $0.properties.generalCategory != .control }))
        return Redactor.redact(printable.trimmingCharacters(in: .whitespaces), secrets: secret.map { [$0] } ?? [])
    }
}

/// One request: the library writes its body (service requests only), and the first read sends it.
final class HTTPStream {
    enum Request {
        /// `GET <base>/info/refs?service=<service>`.
        case advertisement(String)
        /// `POST <base>/<service>`.
        case service(String)
    }

    /// The most bytes an advertisement may have; a remote sending more is refused.
    static let advertisementLimit = 16 << 20

    let owner: HTTPSubtransport
    private let request: Request
    private var body = Data()
    private var received = 0
    private var response: (any SmartHTTPResponse)?

    init(owner: HTTPSubtransport, request: Request) {
        self.owner = owner
        self.request = request
    }

    func write(_ bytes: UnsafeRawBufferPointer) throws {
        guard case .service = request, response == nil else {
            throw GitError(kind: .network, message: "The git library wrote to a request already sent.")
        }
        body.append(contentsOf: bytes)
    }

    func read(into buffer: UnsafeMutableRawBufferPointer) throws -> Int {
        try owner.operation.checkCancelled()
        if response == nil {
            let sent = try owner.send(request, body: body)
            body = Data()
            response = sent
        }
        let count = try response!.read(into: buffer)
        received += count
        if case .advertisement = request, received > Self.advertisementLimit {
            discard()
            throw GitError(kind: .network, message: "The remote's list of branches is too large.")
        }
        return count
    }

    /// Stops a response the library no longer reads.
    func discard() {
        response?.cancel()
        response = nil
    }
}
