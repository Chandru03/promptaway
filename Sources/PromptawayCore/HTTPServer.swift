import Foundation
import Network

struct Request {
    var method: String, path: String, query: [String: String]
    var headers: [String: String], body: Data
    var json: [String: Any] { (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:] }
    var cookies: [String: String] {
        var result: [String: String] = [:]
        for pair in (headers["cookie"] ?? "").split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2 { result[parts[0]] = parts[1] }
        }
        return result
    }

    enum Parsed { case incomplete, invalid, request(Request, consumed: Int) }

    /// `limit` decides from the request, still without its body, how large that may be.
    static func parse(_ data: Data, limit: (Request) -> Int = { _ in 1 << 20 }) -> Parsed {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return data.count > 32_768 ? .invalid : .incomplete }
        let start = data.startIndex
        guard split.lowerBound - start <= 32_768 else { return .invalid }
        let lines = String(decoding: data[start..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count == 3, first[2].hasPrefix("HTTP/1."), let url = URLComponents(string: String(first[1])) else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding"] == nil else { return .invalid }
        let query = Dictionary((url.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        var request = Request(method: String(first[0]), path: url.path, query: query, headers: headers, body: Data())
        var length = 0
        if let text = headers["content-length"] {
            guard let value = Int(text), value >= 0, value <= 1 << 20 || value <= limit(request) else { return .invalid }
            length = value
        }
        let end = split.upperBound + length
        guard data.endIndex >= end else { return .incomplete }
        request.body = Data(data[split.upperBound..<end])
        return .request(request, consumed: end - start)
    }
}

/// A small HTTP/1.1 server on Network.framework. No dependencies, no threads of its own.
final class HTTPServer {
    let port: UInt16
    var onState: ((String?) -> Void)?
    var limit: (Request) -> Int = { _ in 1 << 20 }
    private(set) var isReady = false
    private let queue: DispatchQueue
    private let admit: (String, String) -> Bool
    private let handler: (Request, HTTPConnection) -> Void
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: HTTPConnection] = [:]

    init(port: UInt16, queue: DispatchQueue, admit: @escaping (String, String) -> Bool, handler: @escaping (Request, HTTPConnection) -> Void) {
        self.port = port; self.queue = queue; self.admit = admit; self.handler = handler
    }

    func start() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 30
        tcp.keepaliveInterval = 10
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        guard let listener = try? NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port)!) else {
            onState?("Port \(port) couldn't be opened. Retrying."); return
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready: isReady = true; onState?(nil)
            case .failed, .waiting:
                isReady = false
                onState?("Another app is using port \(port). Retrying.")
            default: isReady = false
            }
        }
        listener.newConnectionHandler = { [weak self] in self?.accept($0) }
        listener.start(queue: queue)
        self.listener = listener
    }

    func stop() {
        listener?.stateUpdateHandler = nil
        listener?.cancel()
        listener = nil
        isReady = false
        connections.values.forEach { $0.close() }
        connections = [:]
    }

    private func accept(_ raw: NWConnection) {
        guard connections.count < 64 else { raw.cancel(); return }
        let connection = HTTPConnection(raw, queue: queue)
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.onClose = { [weak self] in self?.connections[key] = nil }
        connection.limit = { [weak self] in self?.limit($0) ?? 0 }
        connection.onRequest = { [weak self, unowned connection] in self?.handler($0, connection) }
        raw.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self, let connection else { return }
            switch state {
            case .ready:
                guard case .hostPort(let local, _)? = raw.currentPath?.localEndpoint, case .hostPort(let remote, _)? = raw.currentPath?.remoteEndpoint,
                      self.admit("\(local)", "\(remote)") else { connection.close(); return }
                connection.local = "\(local)"; connection.remote = "\(remote)"
                connection.receive()
            case .failed, .cancelled: connection.close()
            default: break
            }
        }
        raw.start(queue: queue)
    }
}

final class HTTPConnection {
    var onClose: (() -> Void)?
    var onRequest: ((Request) -> Void)?
    var limit: (Request) -> Int = { _ in 0 }
    private var allowed: Int?           // for the request that's arriving, so it's worked out once
    /// The two ends of the connection, as "address:port".
    var local = "", remote = ""
    /// What the other side sends while a binary stream is open.
    var onInput: ((Data) -> Void)?
    private var streamClosed: (() -> Void)?
    private let raw: NWConnection, queue: DispatchQueue
    private var buffer = Data(), closed = false, streaming = false, busy = false, waitingSends = 0
    private var timer: DispatchSourceTimer?

    init(_ raw: NWConnection, queue: DispatchQueue) {
        self.raw = raw; self.queue = queue
        arm(after: 60) { [weak self] in self?.close() }
    }

    private func arm(after seconds: Double, repeating: Bool = false, _ action: @escaping () -> Void) {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + seconds, repeating: repeating ? seconds : .infinity, leeway: .seconds(1))
        timer.setEventHandler(handler: action)
        timer.resume()
        self.timer = timer
    }

    func receive() {
        raw.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, finished, error in
            guard let self, !self.closed else { return }
            if let data { if self.streaming { self.onInput?(data) } else { self.buffer.append(data); self.process() } }
            if finished || error != nil { self.close() } else { self.receive() }
        }
    }

    private func process() {
        guard !busy, !streaming, !closed else { return }
        let parsed = Request.parse(buffer, limit: { [self] in
            if allowed == nil { allowed = limit($0) }
            return allowed!
        })
        switch parsed {
        case .incomplete: if allowed != nil { arm(after: 60) { [weak self] in self?.close() } }      // a large file takes its time, as long as it moves
        case .invalid: respond(400, json: ["error": "Bad request"], keepAlive: false)
        case .request(let request, let consumed):
            buffer = Data(buffer.dropFirst(consumed))
            busy = true; allowed = nil
            arm(after: 60) { [weak self] in self?.close() }
            onRequest?(request)
        }
    }

    func respond(_ status: Int, json: Any, headers: [String: String] = [:], keepAlive: Bool = true) {
        let body = (try? JSONSerialization.data(withJSONObject: json)) ?? Data("{}".utf8)
        respond(status, body: body, type: "application/json", headers: headers, keepAlive: keepAlive)
    }

    func respond(_ status: Int, body: Data, type: String, headers: [String: String] = [:], keepAlive: Bool = true) {
        guard !closed else { return }
        var all = headers
        all["Content-Type"] = type
        all["Content-Length"] = "\(body.count)"
        all["Connection"] = keepAlive ? "keep-alive" : "close"
        raw.send(content: head(status, all) + body, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            if error != nil || !keepAlive { return self.close() }
            self.busy = false
            self.process()
        })
    }

    private func head(_ status: Int, _ headers: [String: String]) -> Data {
        var all = ["Cache-Control": "no-store", "X-Content-Type-Options": "nosniff", "X-Frame-Options": "DENY", "Referrer-Policy": "no-referrer",
                   "Content-Security-Policy": "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; img-src 'self' data:; connect-src 'self'; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"]
        all.merge(headers) { $1 }
        return Data(("HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status))\r\n" + all.map { "\($0): \($1)\r\n" }.joined() + "\r\n").utf8)
    }

    /// Server-sent events. A regular ping lets both sides notice a dead connection quickly.
    func startStream(ping: Double = 15, onClosed: @escaping () -> Void) {
        guard !closed else { return onClosed() }
        streaming = true
        streamClosed = onClosed
        push(head(200, ["Content-Type": "text/event-stream", "Connection": "keep-alive"]))
        arm(after: ping, repeating: true) { [weak self] in self?.push(Data("data: {\"type\":\"ping\"}\n\n".utf8)) }
    }

    /// Raw binary frames, for the screen. No pings: frames come often, and TCP keepalive notices a dead link.
    func startBinary(onClosed: @escaping () -> Void) {
        guard !closed else { return onClosed() }
        streaming = true
        streamClosed = onClosed
        timer?.cancel(); timer = nil
        push(head(200, ["Content-Type": "application/octet-stream", "Connection": "keep-alive"]))
    }

    /// Sends not yet handed to the network. A slow link shows up here first.
    var backlog: Int { waitingSends }
    var isClosed: Bool { closed }
    func sendBinary(_ data: Data) { push(data) }

    func sendEvent(_ json: Data) { push(Data("data: ".utf8) + json + Data("\n\n".utf8)) }

    private func push(_ data: Data) {
        guard !closed else { return }
        waitingSends += 1
        // A phone that stopped reading would make this grow forever. It reconnects and catches up.
        guard waitingSends < 256 else { return close() }
        raw.send(content: data, completion: .contentProcessed { [weak self] error in
            self?.waitingSends -= 1
            if error != nil { self?.close() }
        })
    }

    func close() {
        guard !closed else { return }
        closed = true
        timer?.cancel(); timer = nil
        raw.stateUpdateHandler = nil
        raw.cancel()
        streamClosed?(); streamClosed = nil
        onRequest = nil; onInput = nil
        let callback = onClose; onClose = nil
        callback?()
    }
}
