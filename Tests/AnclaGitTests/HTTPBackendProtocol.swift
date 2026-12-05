import AnclaGit
import Foundation

/// An HTTPS git server inside the test process: requests to its hosts made through a session whose configuration
/// lists `HTTPBackendProtocol` are answered by `/usr/bin/git http-backend` run as a CGI program over the bare
/// repositories in `root`, or by canned answers. Nothing reaches the network.
final class HTTPBackend: @unchecked Sendable {
    struct Recorded: Sendable {
        var host: String
        var method: String
        var path: String
        var query: String?
        var authorization: String?
        var bodyLength: Int
    }

    struct Answer: Sendable {
        var status: Int
        var headers: [String: String]
        var body: Data
    }

    /// The host remotes use, unique to this server.
    let host: String
    /// A second host that answers from the same repositories.
    let otherHost: String
    /// The folder whose bare repositories are served: `https://<host>/<name>.git` is `<root>/<name>.git`. Paths
    /// starting with `/moved` are served as if it were not there.
    let root: URL

    private let lock = NSLock()
    private var _requiredAuthorization: String?
    private var _redirects: [String: String] = [:]
    private var _failAfterBytes: Int?
    private var _contentTypeOverride: String?
    private var _receivePackRefusals: [String] = []
    private var _throttle: (bytes: Int, delay: TimeInterval)?
    private var _responder: (@Sendable (Recorded) -> Answer?)?
    private var _onPackStart: (@Sendable () -> Void)?
    private var _recorded: [Recorded] = []

    private static let lock = NSLock()
    nonisolated(unsafe) private static var servers: [String: HTTPBackend] = [:]

    init(root: URL, host: String? = nil) {
        let id = UUID().uuidString.prefix(8).lowercased()
        self.root = root
        self.host = host ?? "git-\(id).example.invalid"
        otherHost = "other-\(id).example.invalid"
        Self.lock.withLock {
            Self.servers[self.host] = self
            Self.servers[otherHost] = self
        }
    }

    /// Removes the server's hosts; call when the test ends.
    func stop() {
        Self.lock.withLock {
            Self.servers[host] = nil
            Self.servers[otherHost] = nil
        }
    }

    static func server(for host: String?) -> HTTPBackend? {
        guard let host = host?.lowercased() else { return nil }
        return lock.withLock { servers[host] }
    }

    /// An `Authorization` value every request must carry; others get 401.
    var requiredAuthorization: String? {
        get { lock.withLock { _requiredAuthorization } }
        set { lock.withLock { _requiredAuthorization = newValue } }
    }

    /// Paths whose GET answers 301 with the given address.
    var redirects: [String: String] {
        get { lock.withLock { _redirects } }
        set { lock.withLock { _redirects = newValue } }
    }

    /// Cuts `git-upload-pack` answers after this many bytes.
    var failAfterBytes: Int? {
        get { lock.withLock { _failAfterBytes } }
        set { lock.withLock { _failAfterBytes = newValue } }
    }

    /// Replaces the content type of `info/refs` answers.
    var contentTypeOverride: String? {
        get { lock.withLock { _contentTypeOverride } }
        set { lock.withLock { _contentTypeOverride = newValue } }
    }

    /// Reasons the next `git-receive-pack` requests are refused with (`ng <ref> <reason>`), one per request, before
    /// requests reach the real backend again.
    var receivePackRefusals: [String] {
        get { lock.withLock { _receivePackRefusals } }
        set { lock.withLock { _receivePackRefusals = newValue } }
    }

    /// Delivers answers in pieces of `bytes`, waiting `delay` before each.
    var throttle: (bytes: Int, delay: TimeInterval)? {
        get { lock.withLock { _throttle } }
        set { lock.withLock { _throttle = newValue } }
    }

    /// Answers requests before the backend when it returns an answer.
    var responder: (@Sendable (Recorded) -> Answer?)? {
        get { lock.withLock { _responder } }
        set { lock.withLock { _responder = newValue } }
    }

    /// Called once the first piece of a `git-upload-pack` answer was delivered.
    var onPackStart: (@Sendable () -> Void)? {
        get { lock.withLock { _onPackStart } }
        set { lock.withLock { _onPackStart = newValue } }
    }

    var recorded: [Recorded] { lock.withLock { _recorded } }

    func record(_ request: Recorded) {
        lock.withLock { _recorded.append(request) }
    }

    func takeReceivePackRefusal() -> String? {
        lock.withLock { _receivePackRefusals.isEmpty ? nil : _receivePackRefusals.removeFirst() }
    }

    /// A session configuration that sends this process's requests to the servers registered here.
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HTTPBackendProtocol.self]
        return configuration
    }

    static func client(timeout: TimeInterval = 10) -> URLSessionSmartHTTPClient {
        URLSessionSmartHTTPClient(configuration: configuration(), requestTimeout: timeout)
    }

    static var gitAvailable: Bool { FileManager.default.isExecutableFile(atPath: "/usr/bin/git") }

    /// Runs `git http-backend` for one request.
    func runBackend(method: String, path: String, query: String?, contentType: String?, body: Data) -> Answer {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["http-backend"]
        var environment = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("GIT_") }
        environment.merge([
            "GIT_PROJECT_ROOT": root.path,
            "GIT_HTTP_EXPORT_ALL": "1",
            "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null",
            "HOME": root.path,
            "REQUEST_METHOD": method,
            "PATH_INFO": path,
            "QUERY_STRING": query ?? "",
            "CONTENT_TYPE": contentType ?? "",
            "CONTENT_LENGTH": "\(body.count)",
            "REMOTE_USER": "test",
            "REMOTE_ADDR": "127.0.0.1",
        ]) { $1 }
        process.environment = environment
        let input = Pipe()
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return Answer(status: 500, headers: [:], body: Data())
        }
        let writer = Thread {
            try? input.fileHandleForWriting.write(contentsOf: body)
            try? input.fileHandleForWriting.close()
        }
        writer.start()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Self.parseCGI(data)
    }

    static func parseCGI(_ data: Data) -> Answer {
        let bytes = [UInt8](data)
        var end = bytes.count
        var bodyStart = bytes.count
        for index in 0..<bytes.count {
            if bytes[index...].starts(with: [13, 10, 13, 10]) {
                end = index
                bodyStart = index + 4
                break
            }
            if bytes[index...].starts(with: [10, 10]) {
                end = index
                bodyStart = index + 2
                break
            }
        }
        var status = 200
        var headers: [String: String] = [:]
        for line in String(decoding: bytes[..<end], as: UTF8.self).split(whereSeparator: \.isNewline) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if name.lowercased() == "status" {
                status = Int(value.prefix { $0.isNumber }) ?? 500
            } else {
                headers[name] = value
            }
        }
        return Answer(status: status, headers: headers, body: Data(bytes[bodyStart...]))
    }

    /// `ng <ref> <reason>` as git's server reports it, inside side-band 1 when the request asked for side-band.
    static func refusal(_ reason: String, request body: Data) -> Answer {
        let first = firstPacketLine(body)
        let command = first.split(separator: "\0", maxSplits: 1).first.map(String.init) ?? ""
        let reference = command.split(separator: " ").last.map(String.init) ?? "refs/heads/main"
        let capabilities = first.split(separator: "\0", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        var report = packetLine("unpack ok\n") + packetLine("ng \(reference) \(reason)\n") + Data("0000".utf8)
        if capabilities.contains("side-band") {
            report = packetLine(Data([1]) + report) + Data("0000".utf8)
        }
        return Answer(status: 200, headers: ["Content-Type": "application/x-git-receive-pack-result"], body: report)
    }

    static func packetLine(_ text: String) -> Data { packetLine(Data(text.utf8)) }

    static func packetLine(_ payload: Data) -> Data {
        Data(String(format: "%04x", payload.count + 4).utf8) + payload
    }

    private static func firstPacketLine(_ body: Data) -> String {
        let bytes = [UInt8](body)
        guard bytes.count >= 4, let length = Int(String(decoding: bytes[0..<4], as: UTF8.self), radix: 16),
              length >= 4, length <= bytes.count
        else { return "" }
        return String(decoding: bytes[4..<length], as: UTF8.self)
    }
}

/// Answers requests for the hosts of registered `HTTPBackend`s.
final class HTTPBackendProtocol: URLProtocol, @unchecked Sendable {
    private let stopLock = NSLock()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool {
        HTTPBackend.server(for: request.url?.host) != nil
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    /// The thread that started loading, where every call to the client is made, and its run loop modes.
    nonisolated(unsafe) private var clientThread: Thread?
    nonisolated(unsafe) private var modes: [String] = [RunLoop.Mode.default.rawValue]

    override func startLoading() {
        let request = self.request
        clientThread = Thread.current
        if let mode = RunLoop.current.currentMode, mode != .default { modes.append(mode.rawValue) }
        Thread.detachNewThread { [self] in
            serve(request)
        }
    }

    /// Calls `body` with the client on the thread that started loading, in order.
    private func onClientThread(_ body: @escaping (any URLProtocolClient) -> Void) {
        guard let clientThread, let client else { return }
        let invocation = Invocation { body(client) }
        invocation.perform(#selector(Invocation.run), on: clientThread, with: nil, waitUntilDone: false, modes: modes)
    }

    override func stopLoading() {
        stopLock.withLock { stopped = true }
    }

    private var isStopped: Bool { stopLock.withLock { stopped } }

    private func serve(_ request: URLRequest) {
        guard let url = request.url, let server = HTTPBackend.server(for: url.host) else { return }
        let body = Self.body(of: request)
        let method = request.httpMethod ?? "GET"
        let recorded = HTTPBackend.Recorded(
            host: url.host?.lowercased() ?? "", method: method, path: url.path, query: url.query,
            authorization: request.value(forHTTPHeaderField: "Authorization"), bodyLength: body.count
        )
        server.record(recorded)

        if method == "GET", let target = server.redirects[url.path], let location = URL(string: target) {
            let response = HTTPURLResponse(url: url, statusCode: 301, httpVersion: "HTTP/1.1", headerFields: ["Location": target])!
            var next = request
            next.url = location
            onClientThread { client in
                client.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
                client.urlProtocolDidFinishLoading(self)
            }
            return
        }

        var answer: HTTPBackend.Answer
        if let canned = server.responder?(recorded) {
            answer = canned
        } else if let required = server.requiredAuthorization, recorded.authorization != required {
            answer = HTTPBackend.Answer(status: 401, headers: ["WWW-Authenticate": "Basic realm=\"test\""], body: Data())
        } else if method == "POST", url.path.hasSuffix("/git-receive-pack"), let reason = server.takeReceivePackRefusal() {
            answer = HTTPBackend.refusal(reason, request: body)
        } else {
            var path = url.path
            if path.hasPrefix("/moved/") { path.removeFirst("/moved".count) }
            answer = server.runBackend(
                method: method, path: path, query: url.query,
                contentType: request.value(forHTTPHeaderField: "Content-Type"), body: body
            )
            if url.path.hasSuffix("/info/refs"), let type = server.contentTypeOverride {
                answer.headers["Content-Type"] = type
            }
        }

        let response = HTTPURLResponse(url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        onClientThread { $0.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        let isPack = method == "POST" && url.path.hasSuffix("/git-upload-pack")
        let limit = isPack ? server.failAfterBytes : nil
        let throttle = server.throttle
        let size = throttle?.bytes ?? 64 * 1024
        var sent = 0
        while sent < answer.body.count {
            if isStopped { return }
            if let delay = throttle?.delay { Thread.sleep(forTimeInterval: delay) }
            // A suspended task reads nothing more, as a real connection stops reading its socket.
            while task?.state == .suspended, !isStopped { Thread.sleep(forTimeInterval: 0.002) }
            var count = min(size, answer.body.count - sent)
            if let limit { count = min(count, limit - sent) }
            if count <= 0 { break }
            let piece = answer.body.subdata(in: sent..<(sent + count))
            onClientThread { $0.urlProtocol(self, didLoad: piece) }
            if sent == 0, isPack { server.onPackStart?() }
            sent += count
        }
        if let limit, sent >= limit, sent < answer.body.count {
            onClientThread { $0.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
            return
        }
        onClientThread { $0.urlProtocolDidFinishLoading(self) }
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// A closure an Objective-C `perform` can run on another thread.
private final class Invocation: NSObject {
    private let body: () -> Void

    init(_ body: @escaping () -> Void) {
        self.body = body
    }

    @objc func run() { body() }
}

