import Foundation

/// The HTTP API. The future iOS and Android apps will use the same routes. See docs/API.md.
final class API {
    private unowned let hub: Hub
    private let webFolder: URL
    private let screen = ScreenShare(), input = InputControl()
    /// Missing in most test modes, where phones then see an older Mac app.
    private var one: OneWindow?
    private var unlockWatcher: NSObjectProtocol?
    private static let types = ["html": "text/html; charset=utf-8", "css": "text/css; charset=utf-8", "js": "text/javascript; charset=utf-8",
                                "png": "image/png", "svg": "image/svg+xml", "webmanifest": "application/manifest+json", "ttf": "font/ttf"]

    init(hub: Hub, webFolder: URL) {
        self.hub = hub; self.webFolder = webFolder; screen.input = input
        screen.preferred = { [weak hub] in hub?.spare.id }
        screen.onStopped = { [weak hub] in hub?.queue.async { hub?.restartWatchers() } }
        let made = ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_TEST"] == "windows" ? TestDesktop() : nil
        screen.testDesktop = made
        made?.listen()
        guard let desktop: Desktop = made ?? (InputControl.testing ? nil : MacDesktop()) else { return }
        let one = OneWindow(desktop: desktop, folder: hub.store.folder, input: input) { [weak screen] in screen?.show($0) }
        screen.onPicture = { [weak one] in one?.noticed() }
        self.one = one
        unlockWatcher = DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.apple.screenIsUnlocked"), object: nil, queue: nil) { [weak screen, weak one] _ in
            screen?.refresh(); one?.unlocked()
        }
    }

    /// Before Promptaway quits.
    func close() { one?.close() }

    func handle(_ request: Request, _ connection: HTTPConnection) {
        guard AccessPolicy.allows(host: request.headers["host"] ?? "") else { return connection.respond(403, json: ["error": "Unknown host"], keepAlive: false) }
        guard request.path.hasPrefix("/api/") else { return file(request, connection) }

        // Files come as they are, one at a time. Browsers ask before sending this type across sites too.
        let isFile = request.method == "POST" && request.path.hasPrefix("/api/files/")
        if request.method == "POST" {
            // Browsers can't send JSON across sites without asking first, and we never agree.
            guard request.headers["content-type"]?.hasPrefix(isFile ? "application/octet-stream" : "application/json") == true, sameOrigin(request) else {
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

        guard let device = device(request) else {
            return connection.respond(401, json: ["error": "This phone isn't paired. Show a pairing code on your Mac."])
        }
        let parts = request.path.split(separator: "/").dropFirst().map(String.init), body = isFile ? [:] : request.json

        switch (request.method, parts.first, parts.count) {
        case ("GET", "state", 1):
            connection.respond(200, json: Hub.object(hub.snapshot()))
        case ("GET", "events", 1):
            var key: UUID?
            let quiet = request.query["quiet"] == "1"
            connection.startStream(ping: quiet ? 120 : 15) { [weak hub] in if let key { hub?.removeListener(key) } }
            key = hub.addListener(.init(device: device.id, session: quiet ? nil : request.query["session"], quiet: quiet, send: { [weak connection] in connection?.sendEvent($0) },
                                        close: { [weak connection] in connection?.close() }))
        case ("GET", "screen", 1):
            guard ScreenShare.allowed else {
                ScreenShare.ask()
                return connection.respond(403, json: ["error": "Allow Promptaway to record your Mac’s screen. On the Mac, open System Settings, then Privacy & Security, then Screen & System Audio Recording, switch on Promptaway, and choose Quit & Reopen."])
            }
            hub.prepareScreen { [self] error in
                guard !connection.isClosed else { return }
                if let error { return connection.respond(error.status, json: ["error": error.message]) }
                screenStream(connection, width: Int(request.query["width"] ?? "") ?? 1600, acks: request.query["acks"] ?? "", audio: request.query["audio"] == "1", windows: request.query["windows"] == "1")
            }
        case ("GET", "sessions", 3) where parts[2] == "messages":
            hub.messages(parts[1]) { result in self.reply(connection, result.map { ["items": Hub.object($0)] }) }
        case ("GET", "sessions", 3) where parts[2] == "recap":
            hub.recap(parts[1]) { result in self.reply(connection, result.map { ["recap": Hub.object($0)] }) }
        case ("GET", "health", 1):
            hub.away.meter.read { [queue = hub.queue] health in queue.async { connection.respond(200, json: Hub.object(health)) } }
        case ("POST", "away", 1):
            guard let on = body["on"] as? Bool else { return bad(connection) }
            // Answer first: joining the hotspot, or falling asleep, cuts this connection.
            connection.respond(200, json: ["ok": true])
            hub.setAway(on)
        case ("POST", "files", 2):
            guard hub.isEncrypted(local: connection.local, remote: connection.remote) else {
                return connection.respond(403, json: ["error": "Files are only sent through Tailscale, and this phone is connected another way."])
            }
            reply(connection, hub.keepFile(id: parts[1], name: request.query["name"] ?? "", request.body).map { ["file": Hub.object($0)] })
        case ("POST", "unlock", 1):
            unlock(request, connection)
        case ("POST", "sessions", 1):
            guard let (text, receipt) = prompt(body) else { return bad(connection) }
            if let earlier = hub.store.state.receipts[receipt] { return connection.respond(200, json: ["session": earlier]) }      // its files are gone by now
            guard let text = attach(text, body, connection) else { return }
            hub.newSession(folder: body["folder"] as? String ?? "", text, picks: picks(body), receipt: receipt) { result in self.reply(connection, result.map { ["session": $0] }) }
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
            if let earlier = hub.store.state.receipts[receipt] { return connection.respond(200, json: ["session": earlier]) }
            guard let text = attach(text, body, connection) else { return }
            hub.prompt(parts[1], text, receipt: receipt, copy: body["copy"] as? Bool == true) { result in self.reply(connection, result.map { ["session": $0] }) }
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

    /// Frames are skipped while the link is slow, and the picture restarts from the next key frame, so it never falls behind.
    private func screenStream(_ connection: HTTPConnection, width: Int, acks: String, audio: Bool, windows: Bool) {
        var key: UUID?, waiting = false
        let queue = hub.queue, screen = screen, one = windows ? one : nil
        let watching = hub.watch { [weak connection] in connection?.close() }
        connection.startBinary { [weak hub] in
            if let key { screen.remove(key); one?.leave(key) }
            hub?.unwatch(watching)
        }
        if hub.spare.id != nil {
            queue.asyncAfter(deadline: .now() + 6) { [weak connection] in
                guard let connection, !connection.isClosed, !screen.hasPicture else { return }
                LidKeeper.note("no picture of the screen after 6 s")
                connection.sendBinary(Self.notice("Your Mac gives no picture with its lid closed. Your sessions still work."))
            }
        }
        // The phone's taps and keys come back on the same connection, one line of JSON each.
        var pending = Data(), told = false
        let input = input
        connection.onInput = { [weak connection] data in
            pending.append(data)
            guard pending.count < 1 << 20 else { connection?.close(); return }
            while let end = pending.firstIndex(of: 10) {
                let line = pending[pending.startIndex..<end]
                pending = Data(pending[(end + 1)...])
                // Sound on or off. Not input, so it needs no permission.
                if line.count < 40, line.range(of: Data("\"audio\"".utf8)) != nil {
                    if let key, let row = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] { screen.setAudio(key, row["on"] as? Bool == true) }
                    continue
                }
                // A frame arrived. Not input, so it needs no permission.
                if line.count < 64, line.range(of: Data("\"got\"".utf8)) != nil {
                    if let key, let row = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], let c = (row["c"] as? NSNumber)?.uint64Value { screen.arrived(key, c) }
                    continue
                }
                // A confirmation that a frame was shown. Not input, so it needs no permission.
                if line.count < 64, line.range(of: Data("\"ack\"".utf8)) != nil {
                    if let key, let row = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], let c = (row["c"] as? NSNumber)?.uint64Value { screen.ack(key, c) }
                    continue
                }
                // Which window to show. Not input either: seeing a window needs no more than seeing the screen.
                if let one, let key, line.count < 200, ["\"show\"", "\"windows\""].contains(where: { line.range(of: Data($0.utf8)) != nil }),
                   let row = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any], ["show", "windows"].contains(row["t"] as? String) {
                    one.handle(row, from: key)
                    continue
                }
                if !input.handle(Data(line)), !told {
                    told = true
                    connection?.sendBinary(Self.notice("To control your Mac from here, allow Promptaway on the Mac: System Settings, then Privacy & Security, then Accessibility. Then open the screen again."))
                }
            }
        }
        key = screen.add(width: width, .init(send: { [weak connection] packet, isKey in
            queue.async {
                guard let connection, !connection.isClosed else { return }
                // Skipped frames are forgotten, so the Mac doesn't wait for them to be shown.
                let captured = packet.count >= 13 ? packet[packet.startIndex + 5 ..< packet.startIndex + 13].reduce(UInt64(0)) { $0 << 8 | UInt64($1) } : 0
                if connection.backlog > 6 {
                    if isKey || !waiting { screen.needKey() }     // ask again if the key frame itself had to be skipped
                    waiting = true
                    if let key { screen.forget(key, captured) }
                    return
                }
                if waiting && !isKey { if let key { screen.forget(key, captured) }; return }
                waiting = false
                connection.sendBinary(packet)
            }
        }, acks: acks == "1" || acks == "2", gots: acks == "2", sendAudio: { [weak connection] packet in
            // Sound is never held back for pacing or dropped for video: it's 16 KB a second, and a missing piece is a click.
            // Only a connection that has stopped moving loses it. The phone's buffer and catch-up keep it in time.
            queue.async { if let connection, !connection.isClosed, connection.backlog < 200 { connection.sendBinary(packet) } }
        }, audio: audio))
        if let key { one?.join(key) { [weak connection] row in queue.async { if let connection, !connection.isClosed { connection.sendBinary(Self.message(row)) } } } }
    }

    /// A message for the person inside the frame stream: flags 2, then JSON.
    static func notice(_ text: String) -> Data { message(["notice": text]) }

    static func message(_ row: [String: Any]) -> Data {
        let json = (try? JSONSerialization.data(withJSONObject: row)) ?? Data()
        var packet = Data()
        withUnsafeBytes(of: UInt32(json.count + 13).bigEndian) { packet.append(contentsOf: $0) }
        packet.append(2)
        packet.append(Data(count: 12))
        packet.append(json)
        return packet
    }

    private var unlocks: [Date] = []

    /// The password is typed only into a locked Mac's lock screen, never kept, and only accepted through Tailscale.
    private func unlock(_ request: Request, _ connection: HTTPConnection) {
        guard hub.isEncrypted(local: connection.local, remote: connection.remote) else {
            return connection.respond(403, json: ["error": "Your Mac’s password is only sent through Tailscale, and this phone is connected another way."])
        }
        guard let password = request.json["password"] as? String, !password.isEmpty, password.count <= 512 else { return bad(connection) }
        unlocks = unlocks.filter { $0.timeIntervalSinceNow > -60 }
        guard unlocks.count < 5 else { return connection.respond(429, json: ["error": "Too many tries. Wait a minute, then try again."]) }
        unlocks.append(Date())
        guard hub.isLocked else { return connection.respond(409, json: ["error": "Your Mac isn’t locked, so nothing was typed."]) }
        // Typing into a Mac whose screen is off reaches nothing, and the phone would say it worked.
        guard InputControl.testing || !hub.lid.status.closed || !SpareDisplay.isAsleep else { return connection.respond(409, json: ["error": Hub.asleep]) }
        guard input.unlock(password) else {
            return connection.respond(403, json: ["error": "To unlock your Mac from here, allow Promptaway on the Mac: System Settings, then Privacy & Security, then Accessibility."])
        }
        if InputControl.testing { hub.testUnlocked() }
        connection.respond(200, json: ["ok": true])
    }

    private func picks(_ body: [String: Any]) -> Setup.Picks {
        Setup.Picks(model: body["model"] as? String, effort: body["effort"] as? String, mode: body["mode"] as? String)
    }

    /// Browsers use the cookie. Native apps send a bearer token.
    private func device(_ request: Request) -> Device? {
        let bearer = request.headers["authorization"].flatMap { $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : nil }
        return (bearer ?? request.cookies["promptaway"]).flatMap { hub.device(token: $0) }
    }

    /// How much a request may carry: a little, except for files from a paired phone.
    func limit(_ request: Request) -> Int { request.path.hasPrefix("/api/files/") && device(request) != nil ? Files.mostBytes : 1 << 20 }

    /// The files were sent before the prompt, which only names them.
    private func attach(_ text: String, _ body: [String: Any], _ connection: HTTPConnection) -> Hub.Prompt? {
        let ids = body["files"] as? [String] ?? []
        guard !ids.isEmpty else { return Hub.Prompt(text: text) }
        guard ids.count <= Files.most else { connection.respond(400, json: ["error": "A prompt can have up to \(Files.most) files."]); return nil }
        guard let files = hub.attached(ids) else { connection.respond(410, json: ["error": "A file is no longer on your Mac. Try again to send it once more."]); return nil }
        guard files.reduce(0, { $0 + $1.size }) <= Files.mostBytes else { connection.respond(413, json: ["error": "The files are too large together. A prompt can have up to 20 MB."]); return nil }
        return Hub.Prompt(text: text, files: files)
    }

    private func prompt(_ body: [String: Any]) -> (String, String)? {
        guard let text = (body["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty || (body["files"] as? [String])?.isEmpty == false, text.count <= 100_000,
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
