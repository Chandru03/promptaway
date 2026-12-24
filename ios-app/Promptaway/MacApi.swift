import Foundation

enum Reply { case ok(Wire.Object), refused(Int, String), offline }
struct Refused: Error { let status: Int }

/// Talks to the Mac with the system's own HTTP client, so the app ships no networking library.
struct MacApi {
    let host: String, port: Int, token: String?

    private static let session: URLSession = {
        let setup = URLSessionConfiguration.ephemeral
        setup.connectionProxyDictionary = [:]       // the token must never pass through a proxy
        setup.httpShouldSetCookies = false
        setup.httpCookieAcceptPolicy = .never
        setup.urlCache = nil
        return URLSession(configuration: setup, delegate: StayHere(), delegateQueue: nil)
    }()

    /// The Mac never redirects. Following one could take the token somewhere else.
    private final class StayHere: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private func request(_ path: String, timeout: Double) -> URLRequest {
        var request = URLRequest(url: URL(string: "http://\(host):\(port)\(path)")!, timeoutInterval: timeout)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return request
    }
    private static let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:")
    private static func safe(_ part: String) -> String { part.addingPercentEncoding(withAllowedCharacters: Self.plain) ?? "" }

    func messages(_ id: String) async -> Reply { await call(request("/api/sessions/\(Self.safe(id))/messages", timeout: 20)) }
    /// What a session did since the last prompt. Refused while it's working, or when the Mac no longer knows.
    func recap(_ id: String) async -> Reply { await call(request("/api/sessions/\(Self.safe(id))/recap", timeout: 8)) }
    func prompt(_ id: String, _ body: Wire.Object) async -> Reply { await post("/api/sessions/\(Self.safe(id))/prompt", body) }
    func start(_ body: Wire.Object) async -> Reply { await post("/api/sessions", body) }
    /// Closes a session where it's open on the Mac, so prompts work here. Closing can take the Mac 10 seconds.
    func move(_ id: String, now: Bool) async -> Reply { await post("/api/sessions/\(Self.safe(id))/move", ["now": now]) }
    func sendNow(_ id: String, _ prompt: String) async -> Reply { await post("/api/sessions/\(Self.safe(id))/queue/\(Self.safe(prompt))/now", [:]) }
    func unqueue(_ id: String, _ prompt: String) async -> Reply { await post("/api/sessions/\(Self.safe(id))/queue/\(Self.safe(prompt))/remove", [:]) }
    func background(_ id: String) async -> Reply { await post("/api/sessions/\(Self.safe(id))/background", [:]) }
    /// Types the password at the Mac's lock screen. The Mac accepts it only through Tailscale.
    func unlock(_ password: String) async -> Reply { await post("/api/unlock", ["password": password]) }
    /// The Mac's screen, with taps and keys going back the other way.
    func screen(width: Int, sound: Bool) -> ScreenLink { ScreenLink(host: host, port: port, token: token ?? "", width: width, sound: sound) }
    /// The Mac answers before it changes networks, because that cuts the connection.
    func away(_ on: Bool) async -> Reply { await post("/api/away", ["on": on]) }
    func health() async -> Reply { await call(request("/api/health", timeout: 10)) }
    func stop(_ id: String) async -> Reply { await post("/api/sessions/\(Self.safe(id))/stop", [:]) }
    func answer(_ id: String, _ body: Wire.Object) async -> Reply { await post("/api/approvals/\(Self.safe(id))", body) }
    func change(_ id: String, _ picks: Picks) async -> Reply { await post("/api/sessions/\(Self.safe(id))/setup", picks.body) }
    func usage(_ session: String?, details: Bool) async -> Reply {
        await call(request("/api/usage?details=\(details ? 1 : 0)" + (session.map { "&session=\(Self.safe($0))" } ?? ""), timeout: 45))
    }
    /// Before the prompt that names it. The time limit counts only while nothing moves, so a large file on a slow link is fine.
    func send(_ file: Attachment, _ data: Data) async -> Reply {
        var request = request("/api/files/\(Self.safe(file.id))?name=\(Self.safe(file.name))", timeout: 30)
        request.httpMethod = "POST"
        request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        return await call(request)
    }
    func setup(folder: String) async -> Reply { await call(request("/api/setup?folder=\(Self.safe(folder))", timeout: 20)) }
    func pair(code: String, name: String) async -> Reply { await post("/api/pair", ["code": code, "name": name, "wantsToken": true]) }

    private func post(_ path: String, _ body: Wire.Object) async -> Reply {
        var request = request(path, timeout: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        return await call(request)
    }

    private func call(_ request: URLRequest) async -> Reply {
        guard let (data, response) = try? await Self.session.data(for: request), let status = (response as? HTTPURLResponse)?.statusCode else { return .offline }
        let json = Wire.object(data)
        return status < 300 ? .ok(json) : .refused(status, json["error"] as? String ?? "Something went wrong. Try again.")
    }

    /// Live updates, until the connection drops or the task is cancelled, which also closes the socket.
    /// The Mac pings every 15 seconds, so 35 quiet seconds mean the connection is dead.
    /// A quiet stream is for an app that's out of sight: only changes worth a notification, and a ping every 2 minutes.
    func events(_ session: String?, quiet: Bool = false, receive: (Event) async -> Void) async throws {
        let request = request("/api/events" + (quiet ? "?quiet=1" : session.map { "?session=\(Self.safe($0))" } ?? ""), timeout: quiet ? 150 : 35)
        // The Mac answers at once. Without this limit, one that's gone would hold up the next try for 35 seconds.
        let opening = Task { try await Self.session.bytes(for: request) }
        let limit = Task { try await Task.sleep(for: .seconds(8)); opening.cancel() }
        defer { limit.cancel() }
        let (bytes, response) = try await withTaskCancellationHandler { try await opening.value } onCancel: { opening.cancel() }
        limit.cancel()
        try await withTaskCancellationHandler {
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { bytes.task.cancel(); throw Refused(status: status) }
            // Split by hand: the system's line reader also breaks on characters that may appear inside the JSON.
            var line = Data()
            let mark = Data("data: ".utf8)
            for try await byte in bytes {
                guard byte == 10 else { line.append(byte); continue }
                if line.starts(with: mark), let event = Wire.event(Data(line.dropFirst(mark.count))) { await receive(event) }
                line.removeAll(keepingCapacity: true)
            }
        } onCancel: { bytes.task.cancel() }
    }
}
