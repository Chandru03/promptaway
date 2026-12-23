import Foundation

/// The HTTP API. The future iOS and Android apps will use the same routes. See docs/API.md.
final class API {
    private unowned let hub: Hub
    private let webFolder: URL
    private static let types = ["html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8",
                                "png": "image/png", "svg": "image/svg+xml", "webmanifest": "application/manifest+json", "ttf": "font/ttf"]

    init(hub: Hub, webFolder: URL) { self.hub = hub; self.webFolder = webFolder }

    func handle(_ request: Request, _ connection: HTTPConnection) {
        guard AccessPolicy.allows(host: request.headers["host"] ?? "") else { return connection.respond(403, json: ["error": "Unknown host"], keepAlive: false) }
        guard request.path.hasPrefix("/api/") else { return file(request, connection) }

        if request.method == "POST" {
            // Browsers can't send JSON across sites without asking first, and we never agree.
            guard request.headers["content-type"]?.hasPrefix("application/json") == true, sameOrigin(request) else {
                return connection.respond(403, json: ["error": "Request refused"])
            }
        }
        if request.method == "POST", request.path == "/api/pair" {
            switch hub.pair(code: request.json["code"] as? String ?? "", name: request.json["name"] as? String ?? "Phone") {
            case .success(let token):
                return connection.respond(200, json: ["ok": true, "token": request.json["wantsToken"] as? Bool == true ? token : ""],
                                          headers: ["Set-Cookie": "promptaway=\(token); Path=/; HttpOnly; SameSite=Strict; Max-Age=31536000"])
            case .failure(let error): return connection.respond(error.status, json: ["error": error.message])
            }
        }

        // Browsers use the cookie. Native apps send a bearer token.
        let bearer = request.headers["authorization"].flatMap { $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : nil }
        guard let token = bearer ?? request.cookies["promptaway"], let device = hub.device(token: token) else {
            return connection.respond(401, json: ["error": "This phone isn't paired. Show a pairing code on your Mac."])
        }
        let parts = request.path.split(separator: "/").dropFirst().map(String.init), body = request.json

        switch (request.method, parts.first, parts.count) {
        case ("GET", "state", 1):
            connection.respond(200, json: Hub.object(hub.snapshot()))
        case ("GET", "events", 1):
            var key: UUID?
            let quiet = request.query["quiet"] == "1"
            connection.startStream(ping: quiet ? 120 : 15) { [weak hub] in if let key { hub?.removeListener(key) } }
            key = hub.addListener(.init(device: device.id, session: quiet ? nil : request.query["session"], quiet: quiet, send: { [weak connection] in connection?.sendEvent($0) },
                                        close: { [weak connection] in connection?.close() }))
        case ("GET", "sessions", 3) where parts[2] == "messages":
            hub.messages(parts[1]) { result in self.reply(connection, result.map { ["items": Hub.object($0)] }) }
        case ("POST", "sessions", 1):
            guard let (text, receipt) = prompt(body) else { return bad(connection) }
            hub.newSession(folder: body["folder"] as? String ?? "", text: text, picks: picks(body), receipt: receipt) { result in self.reply(connection, result.map { ["session": $0] }) }
        case ("GET", "usage", 1):
            hub.usage(request.query["session"], details: request.query["details"] == "1") { result in self.reply(connection, result) }
        case ("GET", "setup", 1):
            hub.setup(folder: request.query["folder"] ?? "") { result in self.reply(connection, result) }
        case ("POST", "sessions", 3) where parts[2] == "setup":
            let picks = picks(body)
            guard !picks.isEmpty else { return bad(connection) }
            hub.change(parts[1], picks) { result in self.reply(connection, result) }
        case ("POST", "sessions", 3) where parts[2] == "prompt":
            guard let (text, receipt) = prompt(body) else { return bad(connection) }
            hub.prompt(parts[1], text: text, receipt: receipt, copy: body["copy"] as? Bool == true) { result in self.reply(connection, result.map { ["session": $0] }) }
        case ("POST", "sessions", 3) where parts[2] == "move":
            hub.move(parts[1], now: body["now"] as? Bool == true) { result in self.reply(connection, result.map { ["ok": true] }) }
        case ("POST", "sessions", 3) where parts[2] == "background":
            reply(connection, hub.background(parts[1]).map { ["ok": true] })
        case ("POST", "sessions", 5) where parts[2] == "queue" && parts[4] == "now":
            reply(connection, hub.sendNow(parts[1], parts[3]).map { ["ok": true] })
        case ("POST", "sessions", 5) where parts[2] == "queue" && parts[4] == "remove":
            reply(connection, hub.unqueue(parts[1], parts[3]).map { ["ok": true] })
        case ("POST", "sessions", 3) where parts[2] == "stop":
            reply(connection, hub.stop(parts[1]).map { ["ok": true] })
        case ("POST", "approvals", 2):
            guard let allow = body["allow"] as? Bool else { return bad(connection) }
            reply(connection, hub.answer(parts[1], allow: allow, answers: body["answers"] as? [String: String], note: body["note"] as? String).map { ["ok": true] })
        default:
            connection.respond(404, json: ["error": "Not found"])
        }
    }

    private func picks(_ body: [String: Any]) -> Setup.Picks {
        Setup.Picks(model: body["model"] as? String, effort: body["effort"] as? String, mode: body["mode"] as? String)
    }

    private func prompt(_ body: [String: Any]) -> (String, String)? {
        guard let text = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, text.count <= 100_000,
              let receipt = body["id"] as? String, (8...64).contains(receipt.count) else { return nil }
        return (text, receipt)
    }

    private func sameOrigin(_ request: Request) -> Bool {
        guard let origin = request.headers["origin"] else { return true }   // native apps send none
        return origin.components(separatedBy: "://").last == request.headers["host"]
    }

    private func bad(_ connection: HTTPConnection) { connection.respond(400, json: ["error": "That request was incomplete."]) }

    private func reply(_ connection: HTTPConnection, _ result: Result<[String: Any], HubError>) {
        switch result {
        case .success(let json): connection.respond(200, json: json)
        case .failure(let error): connection.respond(error.status, json: ["error": error.message])
        }
    }

    private func file(_ request: Request, _ connection: HTTPConnection) {
        let name = request.path == "/" || request.path == "/pair" ? "index.html" : String(request.path.dropFirst())
        guard request.method == "GET", !name.contains("/"), !name.hasPrefix("."), let type = Self.types[(name as NSString).pathExtension],
              let data = try? Data(contentsOf: webFolder.appendingPathComponent(name)) else {
            return connection.respond(404, json: ["error": "Not found"])
        }
        connection.respond(200, body: data, type: type, headers: ["Cache-Control": type == "font/ttf" ? "max-age=2592000" : "no-cache"])
    }
}
