import CoreGraphics
import CoreMedia
import Foundation
import Network
import Observation

/// One thing to do on the Mac. The format is described in InputControl.swift.
struct Input: Equatable, Sendable {
    var t: String, x = 0.0, y = 0.0, b = 0, n = 1, k = 0, m: [String] = [], s = "", c: UInt64 = 0

    var json: Data {
        var row: [String: Any] = ["t": t]
        switch t {
        case "move", "to", "scroll": row["x"] = x; row["y"] = y
        case "down", "up": row["b"] = b
        case "click": row["b"] = b; row["n"] = n
        case "key": row["k"] = k; row["m"] = m
        case "text": row["s"] = s
        case "media": row["k"] = s
        case "ack", "got": row["c"] = c
        case "audio": row["on"] = b == 1
        case "show": row["window"] = c; if c != 0 { row["w"] = Int(x); row["h"] = Int(y); row["px"] = k }
        default: break
        }
        return (try? JSONSerialization.data(withJSONObject: row)) ?? Data()
    }

    static func key(_ code: Int, _ mods: String...) -> Input { Input(t: "key", k: code, m: mods) }
    static func click(right: Bool = false, count: Int = 1) -> Input { Input(t: "click", b: right ? 1 : 0, n: count) }

    /// Moves and scrolls that piled up are added together, so a slow link doesn't fall behind. One line of JSON each.
    static func lines(_ inputs: [Input]) -> Data {
        var merged: [Input] = []
        for next in inputs {
            if let last = merged.last, last.t == next.t, next.t == "move" || next.t == "scroll" { merged[merged.count - 1].x += next.x; merged[merged.count - 1].y += next.y }
            else { merged.append(next) }
        }
        return merged.reduce(into: Data()) { $0.append($1.json); $0.append(10) }
    }
}

/// What the screen view says about the picture.
struct ScreenStats: Equatable, Sendable { var fps = 0, delay = 0, kbps = 0, width = 0, height = 0 }

/// One piece of the stream: 4-byte length of the rest, then this head, then the data. All numbers are big-endian. See ScreenShare.swift.
struct Packet: Equatable {
    static let head = 13, most = 16 << 20
    enum Kind { case frame(key: Bool), notice, sound }
    var flags: UInt8, captured: UInt64, width: Int, height: Int

    var kind: Kind { flags == 4 ? .sound : flags == 2 ? .notice : .frame(key: flags == 1) }

    static func number(_ data: Data) -> UInt64 { data.reduce(0) { $0 << 8 | UInt64($1) } }
    /// From the first 17 bytes: how many bytes of data follow, and what they are. Nothing if they make no sense.
    static func read(_ data: Data) -> (Packet, length: Int)? {
        guard data.count == 4 + head else { return nil }
        let at = { (from: Int, count: Int) in number(data.dropFirst(from).prefix(count)) }
        let length = Int(at(0, 4))
        guard length >= head, length <= most else { return nil }
        return (Packet(flags: data[data.startIndex + 4], captured: at(5, 8), width: Int(at(13, 2)), height: Int(at(15, 2))), length - head)
    }
}

/// H.264 as the Mac sends it has start codes between its parts. Apple's decoder wants lengths instead, and the parameter sets apart.
enum NAL {
    static func split(_ data: Data) -> [Data] {
        var starts: [(code: Int, body: Int)] = []
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var i = 0
            let end = bytes.count
            while i + 2 < end {
                if bytes[i + 2] > 1 { i += 3 }                                    // no start code can cover this byte
                else if bytes[i] == 0, bytes[i + 1] == 0, bytes[i + 2] == 1 { starts.append((i > 0 && bytes[i - 1] == 0 ? i - 1 : i, i + 3)); i += 3 }
                else { i += 1 }
            }
        }
        return starts.enumerated().compactMap { index, start in
            let end = index + 1 < starts.count ? starts[index + 1].code : data.count
            return end > start.body ? data.subdata(in: data.startIndex + start.body ..< data.startIndex + end) : nil
        }
    }
    static func kind(_ unit: Data) -> UInt8 { (unit.first ?? 0) & 31 }
    static let sps: UInt8 = 7, pps: UInt8 = 8

    /// The picture itself, each part behind its 4-byte length.
    static func joined(_ units: [Data]) -> Data {
        units.filter { kind($0) != sps && kind($0) != pps }.reduce(into: Data()) { out, unit in
            withUnsafeBytes(of: UInt32(unit.count).bigEndian) { out.append(contentsOf: $0) }
            out.append(unit)
        }
    }
}

/// One connection to the Mac's screen: video frames come down it, and taps and keys go up it, so input never waits
/// behind another request. A plain socket, because the system's HTTP client can't send after it has started reading.
final class ScreenLink: @unchecked Sendable {
    private let host: String, port: Int, token: String, width: Int
    private let queue = DispatchQueue(label: "promptaway.screen", qos: .userInteractive)
    // Everything below is used only on `queue`.
    private var connection: NWConnection?
    private var waiting: [Input] = [], writing = false, open = false
    private var player: SoundPlayer?
    private var hears: Bool
    private var decoder: Decoder?
    private var finish: ((String?) -> Void)?
    private var frames = 0, bytes = 0, delays = 0.0, since = 0.0
    private var size = (w: 0, h: 0), stopped = false
    private var onStats: (ScreenStats) -> Void = { _ in }, onSize: (Int, Int) -> Void = { _, _ in }, onNews: (Wire.Object) -> Void = { _ in }

    init(host: String, port: Int, token: String, width: Int, sound: Bool) { self.host = host; self.port = port; self.token = token; self.width = width; hears = sound }

    static let dropped = "The connection to your Mac’s screen dropped."

    /// The Mac's sound. Switching it off also stops the Mac sending it.
    func setSound(_ on: Bool) {
        queue.async { [self] in
            guard hears != on else { return }
            hears = on
            if !on { player?.close(); player = nil }
            put(Input(t: "audio", b: on ? 1 : 0))
        }
    }

    /// Never blocks.
    func send(_ input: Input) { queue.async { [self] in put(input) } }

    private func put(_ input: Input) { waiting.append(input); write() }

    private func write() {
        guard open, !writing, !waiting.isEmpty, let connection else { return }
        writing = true
        let data = Input.lines(waiting)
        waiting = []
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard let self else { return }
            self.writing = false
            if error == nil { self.write() }
        })
    }

    /// Runs until it's cancelled or the connection drops. Returns a message for the person if it ended with a problem.
    /// The callbacks come on the main queue.
    func run(show: @escaping (CMSampleBuffer) -> Void, onSize: @escaping (Int, Int) -> Void, onStats: @escaping (ScreenStats) -> Void, onNews: @escaping (Wire.Object) -> Void) async -> String? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                queue.async { [self] in
                    if stopped { return done.resume(returning: nil) }        // cancelled before it began
                    self.onSize = { w, h in DispatchQueue.main.async { onSize(w, h) } }
                    self.onStats = { stats in DispatchQueue.main.async { onStats(stats) } }
                    self.onNews = { row in DispatchQueue.main.async { onNews(row) } }
                    finish = { done.resume(returning: $0) }
                    decoder = Decoder(show: { [weak self] picture, captured in show(picture); self?.send(Input(t: "ack", c: captured)) },
                                      broken: { [weak self] in self?.queue.async { self?.end(Self.dropped) } })     // a new connection starts with a whole picture
                    connect()
                }
            }
        } onCancel: { queue.async { [self] in stopped = true; end(nil) } }
    }

    /// Once. Whatever comes later is ignored.
    private func end(_ message: String?) {
        guard let done = finish else { return }
        finish = nil; open = false
        connection?.stateUpdateHandler = nil; connection?.cancel(); connection = nil
        player?.close(); player = nil
        decoder?.close(); decoder = nil
        done(message)
    }

    private func connect() {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 8
        // A still, silent screen sends nothing at all, so silence isn't a reason to give up. This notices a dead link.
        tcp.enableKeepalive = true; tcp.keepaliveIdle = 5; tcp.keepaliveInterval = 3; tcp.keepaliveCount = 3
        let setup = NWParameters(tls: nil, tcp: tcp)
        setup.preferNoProxies = true           // the token must never pass through a proxy
        setup.serviceClass = .responsiveData
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: self.port)) else { return end(Self.dropped) }
        let connection = NWConnection(host: .init(host), port: port, using: setup)
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let ask = "GET /api/screen?width=\(self.width)&acks=2&audio=\(self.hears ? 1 : 0)&windows=1 HTTP/1.1\r\nHost: \(self.host):\(self.port)\r\nAuthorization: Bearer \(self.token)\r\n\r\n"
                connection.send(content: Data(ask.utf8), completion: .contentProcessed { _ in })
                self.readHead(Data())
            // Waiting means "not now": the caller tries again with a new link.
            case .waiting, .failed, .cancelled: self.end(Self.dropped)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    /// Byte by byte would be slow, and reading more would swallow the first frame, so what's left over is passed on.
    private func readHead(_ before: Data) {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, finished, error in
            guard let self, self.finish != nil else { return }
            let all = before + (data ?? Data())
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else {
                return finished || error != nil || all.count > 16_384 ? self.end(Self.dropped) : self.readHead(all)
            }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self), rest = Data(all[end.upperBound...])
            let status = Int(head.prefix(while: { $0 != "\r\n" }).split(separator: " ").dropFirst().first ?? "") ?? 0
            guard status == 200 else {
                let length = head.split(separator: "\r\n").first { $0.lowercased().hasPrefix("content-length:") }.flatMap { Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) } ?? 0
                return self.read(min(length, 65_536), rest) { body in
                    let error = ((try? JSONSerialization.jsonObject(with: body)) as? [String: Any])?["error"] as? String
                    self.end(error.flatMap { $0.isEmpty ? nil : $0 } ?? "Your Mac refused (\(status)).")
                }
            }
            self.open = true; self.since = Date().timeIntervalSince1970
            self.write()
            self.readPacket(rest)
        }
    }

    /// Exactly `count` bytes, some of which may be here already. More than that is only ever left over once, from the head.
    private func read(_ count: Int, _ have: Data, _ then: @escaping (Data) -> Void) {
        guard have.count < count else { return then(have) }
        connection?.receive(minimumIncompleteLength: count - have.count, maximumLength: count - have.count) { [weak self] data, _, _, error in
            guard let self, self.finish != nil else { return }
            guard let data, have.count + data.count == count else { return self.end(Self.dropped) }
            then(have.isEmpty ? data : have + data)
        }
    }

    private func readPacket(_ have: Data) {
        read(4 + Packet.head, have) { [self] start in
            guard let (packet, length) = Packet.read(start.prefix(4 + Packet.head)) else { return end(Self.dropped) }
            read(length, Data(start.dropFirst(4 + Packet.head))) { [self] body in
                take(packet, body.prefix(length))
                if finish != nil { readPacket(Data(body.dropFirst(length))) }
            }
        }
    }

    private func take(_ packet: Packet, _ data: Data) {
        switch packet.kind {
        case .sound:
            guard hears else { return }
            if player == nil { player = SoundPlayer() }
            player?.play(data)
        case .notice:
            onNews(Wire.object(data))
        case .frame(let key):
            // It arrived. The Mac paces itself by this, not by when it's shown.
            put(Input(t: "got", c: packet.captured))
            if size != (packet.width, packet.height) { size = (packet.width, packet.height); onSize(packet.width, packet.height) }
            // Never skip one: every frame builds on the one before.
            decoder?.add(Data(data), key: key, captured: packet.captured)
            let now = Date().timeIntervalSince1970
            frames += 1; bytes += data.count + 17; delays += now * 1000 - Double(packet.captured)
            if now - since >= 1 {
                onStats(ScreenStats(fps: Int((Double(frames) / (now - since)).rounded()), delay: Int(delays / Double(frames)), kbps: Int(Double(bytes) * 8 / (now - since) / 1000), width: size.w, height: size.h))
                frames = 0; bytes = 0; delays = 0; since = now
            }
        }
    }
}

/// A window that can be shown by itself. `state` says why it can't be seen on the Mac right now, such as "Minimised". Titles can be private: show them, but never store or log them.
struct MacWindow: Equatable, Identifiable { var id: UInt64, title: String, detail = "", state: String? = nil }
/// An app whose windows can be shown by themselves. `note` says why there are none.
struct MacApp: Equatable, Identifiable { var id: String, name: String, windows: [MacWindow] = [], note: String? = nil }
/// What the picture shows: one window, or with `window` 0 the whole screen. `again`: a window with a problem may still be brought back.
struct MacView: Equatable { var window: UInt64 = 0, app = "", title = "", detail = "", problem: String? = nil, again = false }
/// The room for the picture: in points, and its width in pixels.
struct PictureArea: Equatable { var w: Int, h: Int, px: Int }

/// Chooses between the Mac's whole screen and a single window of VS Code or Chrome. The Mac does the work: it brings the window forward,
/// gives it the shape of this phone's picture, and puts it back afterwards. An older Mac app says nothing about windows, and then `apps`
/// stays nil and no buttons show.
@Observable final class WindowPicker {
    private(set) var apps: [MacApp]?
    private(set) var view = MacView()
    /// The app whose windows are listed for choosing.
    private(set) var list: MacApp?
    /// The name of what was chosen, until it shows.
    private(set) var opening: String?
    var note: String?
    /// The app that was tapped, while the Mac looks up its windows.
    @ObservationIgnored private var asked: String?
    @ObservationIgnored private var wanted: UInt64 = 0
    @ObservationIgnored private var area: PictureArea?
    @ObservationIgnored private let send: (Input) -> Void

    init(send: @escaping (Input) -> Void) { self.send = send }

    /// A new connection. What was chosen before is asked for again, once the Mac says that it can.
    func connecting() { apps = nil; asked = nil; opening = nil; list = nil }

    /// The app's only window opens at once. With more, they're listed. Tapping the app that's showing lists its others.
    func tap(_ app: String) { note = nil; asked = app; send(Input(t: "windows")) }

    func choose(_ window: MacWindow) {
        list = nil; note = nil
        if window.id == view.window, view.problem == nil { return }
        wanted = window.id; opening = window.title
        show()
    }
    func whole() {
        list = nil; note = nil; asked = nil; opening = nil; wanted = 0
        if view.window != 0 { show() }
    }
    func again() { if view.window != 0 { wanted = view.window; opening = view.title; show() } }
    func closeList() { list = nil }

    /// The picture has another shape, because the phone was turned or the controls were hidden. The window follows.
    func resized(_ now: PictureArea) {
        guard now != area, now.w > 0, now.h > 0 else { return }
        area = now
        if wanted != 0, apps != nil, view.problem == nil { show() }
    }

    private func show() { if let area { send(Input(t: "show", x: Double(area.w), y: Double(area.h), k: area.px, c: wanted)) } }

    func heard(_ row: Wire.Object) {
        let first = apps == nil
        if let all = Self.apps(row) {
            apps = all
            list = list.flatMap { open in all.first { $0.id == open.id && !$0.windows.isEmpty } }
            if let id = asked {
                asked = nil
                if let app = all.first(where: { $0.id == id }) {
                    if app.windows.isEmpty { note = app.note } else if app.windows.count == 1 { choose(app.windows[0]) } else { list = app }
                }
            }
            if first, wanted != 0 { return show() }      // back after a dropped connection
        }
        if let now = Self.view(row) { view = now; opening = nil; if now.window != 0 || wanted == 0 || !first { wanted = now.window } }
        if let text = row["notice"] as? String, !text.isEmpty { note = text; opening = nil }
    }

    private static func filled(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
    private static func number(_ value: Any?) -> UInt64 { (value as? NSNumber)?.uint64Value ?? 0 }
    private static func apps(_ row: Wire.Object) -> [MacApp]? {
        (row["apps"] as? [Wire.Object])?.map { app in
            MacApp(id: app["id"] as? String ?? "", name: app["name"] as? String ?? "", windows: (app["windows"] as? [Wire.Object] ?? []).map {
                MacWindow(id: number($0["id"]), title: $0["title"] as? String ?? "", detail: $0["detail"] as? String ?? "", state: filled($0["state"]))
            }.unique(\.id), note: filled(app["note"]))
        }.unique(\.id)
    }
    private static func view(_ row: Wire.Object) -> MacView? {
        (row["view"] as? Wire.Object).map { MacView(window: number($0["window"]), app: $0["app"] as? String ?? "", title: $0["title"] as? String ?? "", detail: $0["detail"] as? String ?? "",
                                                   problem: filled($0["problem"]), again: $0["again"] as? Bool ?? false) }
    }
}

/// Keeps the Mac's sound smooth over a jumpy network, the way music apps do: decoded sound waits here a little before it's played,
/// so a piece that arrives late still arrives in time. If the network is jumpier than that, the wait grows by itself, and it shrinks
/// again slowly while all is well, so sound stays close to the picture. Running dry fades out instead of clicking.
/// Pure logic: `now` is in milliseconds, and pieces are 16-bit stereo at 48 kHz.
struct SoundBuffer {
    static let perMs = 48 * 2, least = 80, most = 400, calm = 15_000, catchUp = 250, hold = 15
    var target = 100
    private var pieces: [[Int16]] = []
    private var samples = 0, waiting = true, calmSince = 0
    private(set) var gaps = 0, dropped = 0

    init(target: Int = 100) { self.target = target }
    var queuedMs: Int { samples / Self.perMs }

    mutating func put(_ pcm: [Int16]) {
        guard !pcm.isEmpty else { return }
        pieces.append(pcm); samples += pcm.count
        // Far behind, after the network stalled and then caught up all at once: skip ahead so sound doesn't trail the picture.
        if queuedMs > target + Self.catchUp {
            while queuedMs > target + 40, pieces.count > 1 { samples -= pieces.removeFirst().count; dropped += 1 }
            Self.fade(&pieces[0], up: true)
        }
    }

    /// The next piece to play, or nothing to wait a moment. `ahead` is how many milliseconds the speaker still has to play.
    /// The last piece is held back while the speaker has enough, because one more may arrive to follow it.
    mutating func take(now: Int, ahead: Int) -> [Int16]? {
        if waiting {
            guard !pieces.isEmpty, queuedMs + ahead >= target else { return nil }
            waiting = false; calmSince = now
            var piece = pop()
            Self.fade(&piece, up: true)
            return piece
        }
        if pieces.isEmpty {
            if ahead < 5 { waiting = true }     // ran dry without warning, which only a stall in this phone causes
            return nil
        }
        if pieces.count == 1, ahead >= Self.hold { return nil }
        if now - calmSince > Self.calm, target > Self.least { target = max(Self.least, target - 10); calmSince = now }
        var piece = pop()
        if pieces.isEmpty {
            // The speaker is about to run dry: fade this one out, wait longer from now on, and refill before playing on.
            Self.fade(&piece, up: false)
            gaps += 1
            target = min(Self.most, target + 40)
            waiting = true
        }
        return piece
    }

    private mutating func pop() -> [Int16] { let piece = pieces.removeFirst(); samples -= piece.count; return piece }

    /// Ramps a piece in place, so starting or stopping is a soft edge rather than a click.
    static func fade(_ pcm: inout [Int16], up: Bool) {
        let frames = pcm.count / 2
        for f in 0..<frames {
            let gain = up ? Float(f) / Float(frames) : 1 - Float(f) / Float(frames)
            pcm[f * 2] = Int16(Float(pcm[f * 2]) * gain); pcm[f * 2 + 1] = Int16(Float(pcm[f * 2 + 1]) * gain)
        }
    }
}

/// A Mac trackpad on glass. Positions are in points and times in milliseconds.
/// One finger moves the pointer, faster when you move faster. Tap clicks, and quick taps double and triple click.
/// Two fingers scroll, and a two-finger tap is a right click. Three fingers swipe between spaces, or up to Mission Control.
/// Rest one finger to pick something up: it stays held until the next tap, so you can lift and slide again.
final class Trackpad {
    enum Feel { case tap, hold, swipe }
    static let holdAfter = 450
    private static let slop = 7.0

    private(set) var locked = false
    /// Set when a gesture ends in a quick two-finger scroll, so the page can glide on. Points per millisecond.
    var onFling: (Double, Double) -> Void = { _, _ in }
    var onFeel: (Feel) -> Void = { _ in }
    private let emit: (Input) -> Void

    private struct Finger { var x: Double, y: Double, t: Int }
    private var fingers: [Int: Finger] = [:]
    private var start = 0, most = 0, travel = 0.0
    private var held = false, lockedNow = false, swiped = false, scrolled = false, fromTap = false
    private var swipeX = 0.0, swipeY = 0.0, vx = 0.0, vy = 0.0
    private var lastTap = -10_000, taps = 0

    init(emit: @escaping (Input) -> Void) { self.emit = emit }

    func down(_ id: Int, _ x: Double, _ y: Double, _ t: Int) {
        if fingers.isEmpty {
            start = t; most = 0; travel = 0; swiped = false; swipeX = 0; swipeY = 0; scrolled = false; vx = 0; vy = 0; lockedNow = false
            fromTap = !locked && taps == 1 && t - lastTap < 280
        }
        fingers[id] = Finger(x: x, y: y, t: t)
        most = max(most, fingers.count)
    }

    func move(_ id: Int, _ x: Double, _ y: Double, _ t: Int) {
        guard let finger = fingers[id] else { return }
        let dx = x - finger.x, dy = y - finger.y, dt = Double(max(1, t - finger.t))
        fingers[id] = Finger(x: x, y: y, t: t)
        travel += hypot(dx, dy) / Double(fingers.count)
        if fingers.count == 1, most == 1 {
            if travel < Self.slop, !held, !locked { return }
            if fromTap, !held { emit(Input(t: "down")); held = true; fromTap = false }
            let gain = 1.25 * (1 + 1.8 * min(hypot(dx, dy) / dt, 1.6))
            emit(Input(t: "move", x: dx * gain, y: dy * gain))
        } else if fingers.count == 2, !swiped {
            if travel < Self.slop, !scrolled { return }
            scrolled = true
            let sx = dx * 1.1, sy = dy * 1.1
            emit(Input(t: "scroll", x: sx, y: sy))
            vx = 0.7 * vx + 0.3 * (sx * 2 / dt); vy = 0.7 * vy + 0.3 * (sy * 2 / dt)
        } else if fingers.count >= 3 {
            swipeX += dx / Double(fingers.count); swipeY += dy / Double(fingers.count)
            guard !swiped, hypot(swipeX, swipeY) > 40 else { return }
            swiped = true
            // Up: Mission Control. Down: this app's windows. Sideways: the space beside this one.
            emit(.key(abs(swipeY) > abs(swipeX) ? (swipeY < 0 ? 126 : 125) : swipeX < 0 ? 124 : 123, "ctrl"))
            onFeel(.swipe)
        }
    }

    /// Call when one finger may have rested for `holdAfter`, so a long press can pick something up.
    func tick(_ t: Int) {
        guard fingers.count == 1, most == 1, !held, !locked, travel < Self.slop, t - start >= Self.holdAfter else { return }
        emit(Input(t: "down")); held = true; locked = true; lockedNow = true
        onFeel(.hold)
    }

    func up(_ id: Int, _ t: Int) {
        guard fingers.removeValue(forKey: id) != nil, fingers.isEmpty else { return }
        let quick = travel < Self.slop && t - start < 300
        if locked {
            if !lockedNow, quick, most == 1 { emit(Input(t: "up")); held = false; locked = false; onFeel(.tap) }     // else still holding it: lift and slide again
        } else if held { emit(Input(t: "up")); held = false }        // tap, then drag
        else if quick, !swiped, most == 1 {
            taps = t - lastTap < 350 ? min(taps + 1, 3) : 1
            lastTap = t
            emit(.click(count: taps)); onFeel(.tap)
        } else if quick, !swiped, most == 2 { taps = 0; emit(.click(right: true)); onFeel(.tap) }
        else if scrolled, hypot(vx, vy) > 0.25 { onFling(vx, vy) }
    }

    /// iOS took the touches away, for a call or a system gesture.
    func cancel() { fingers = [:]; if held, !locked { emit(Input(t: "up")); held = false } }
}

/// Touches on the picture itself, while the controls show: tap clicks there, a long press right-clicks, one finger scrolls like a page,
/// and two fingers zoom and move the picture.
@Observable final class PictureTouch {
    private(set) var zoom = 1.0
    private(set) var pan = CGPoint.zero
    @ObservationIgnored var box = CGSize(width: 1, height: 1)
    @ObservationIgnored var shape = 1.54
    @ObservationIgnored var onFeel: (Trackpad.Feel) -> Void = { _ in }
    @ObservationIgnored private let emit: (Input) -> Void
    @ObservationIgnored private var fingers: [Int: CGPoint] = [:]
    @ObservationIgnored private var first = CGPoint.zero
    @ObservationIgnored private var start = 0
    @ObservationIgnored private var moved = false
    @ObservationIgnored private var multi = false
    @ObservationIgnored private var held = false
    @ObservationIgnored private var lastTap = (t: -10_000, at: CGPoint.zero)
    @ObservationIgnored private var taps = 0
    static let holdAfter = 500

    init(emit: @escaping (Input) -> Void) { self.emit = emit }

    /// Where the Mac's screen sits inside the box, before zooming.
    var frame: CGRect {
        let wide = box.width / box.height > shape
        let size = wide ? CGSize(width: box.height * shape, height: box.height) : CGSize(width: box.width, height: box.width / shape)
        return CGRect(origin: CGPoint(x: (box.width - size.width) / 2, y: (box.height - size.height) / 2), size: size)
    }

    /// 0 to 1 across the Mac's screen, or nothing beside it.
    func toMac(_ at: CGPoint) -> CGPoint? {
        let frame = frame, x = ((at.x - pan.x) / zoom - frame.minX) / frame.width, y = ((at.y - pan.y) / zoom - frame.minY) / frame.height
        return (0...1).contains(x) && (0...1).contains(y) ? CGPoint(x: x, y: y) : nil
    }

    func fit() { zoom = 1; pan = .zero }
    private func clamp(_ zoom: Double, _ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, box.width - box.width * zoom), 0), y: min(max(p.y, box.height - box.height * zoom), 0))
    }
    /// Another size, for example when the phone is turned, must not leave the picture out of view.
    func resized(_ new: CGSize) { if new != box, new.width > 0, new.height > 0 { box = new; if zoom != 1 { pan = clamp(zoom, pan) } } }

    func down(_ id: Int, _ at: CGPoint, _ t: Int) {
        if fingers.isEmpty { first = at; start = t; moved = false; multi = false; held = false }
        fingers[id] = at
        if fingers.count > 1 { multi = true }
    }

    func move(_ id: Int, _ at: CGPoint) {
        guard let before = fingers[id] else { return }
        if fingers.count >= 2 {
            let was = spread()
            fingers[id] = at
            let now = spread()
            let next = min(max(zoom * (was.size > 1 ? now.size / was.size : 1), 1), 4), ratio = next / zoom
            // The point between the fingers stays under them.
            pan = clamp(next, CGPoint(x: now.middle.x - (was.middle.x - pan.x) * ratio, y: now.middle.y - (was.middle.y - pan.y) * ratio))
            zoom = next
        } else {
            if multi { fingers[id] = at; return }
            if !moved, hypot(at.x - first.x, at.y - first.y) > 8 { moved = true }
            fingers[id] = at
            guard moved, !held else { return }
            let dx = at.x - before.x, dy = at.y - before.y
            if zoom > 1.01 { pan = clamp(zoom, CGPoint(x: pan.x + dx, y: pan.y + dy)) } else { emit(Input(t: "scroll", x: dx * 2.2, y: dy * 2.2)) }
        }
    }

    private func spread() -> (middle: CGPoint, size: Double) {
        let all = Array(fingers.values), count = Double(all.count)
        let middle = CGPoint(x: all.reduce(0) { $0 + $1.x } / count, y: all.reduce(0) { $0 + $1.y } / count)
        return (middle, all.reduce(0) { $0 + hypot($1.x - middle.x, $1.y - middle.y) } / count)
    }

    /// Call when a finger may have rested for `holdAfter`.
    func tick(_ t: Int) {
        guard fingers.count == 1, !moved, !multi, !held, t - start >= Self.holdAfter, let at = toMac(first) else { return }
        held = true
        emit(Input(t: "to", x: at.x, y: at.y)); emit(.click(right: true)); onFeel(.hold)
    }

    func up(_ id: Int, _ t: Int) {
        guard fingers.removeValue(forKey: id) != nil, fingers.isEmpty, !moved, !multi, !held, t - start < 450, let at = toMac(first) else { return }
        taps = start - lastTap.t < 350 && hypot(lastTap.at.x - at.x, lastTap.at.y - at.y) < 0.02 ? min(taps + 1, 3) : 1
        lastTap = (start, at)
        emit(Input(t: "to", x: at.x, y: at.y)); emit(.click(count: taps)); onFeel(.tap)
    }
    func cancel() { fingers = [:] }
}

/// A key on the Mac keyboard. `code` is the Mac's key code, the same whatever the layout.
struct KeyDef: Equatable {
    var label: String, code = -1, upper: String?, width = 1.0
    var mod: String?, media: String?, glyph: Glyph?, mods: [String] = []
    var repeats = false, caps = false, small = false
    /// Drawn as a bare icon, like the top row of a MacBook keyboard.
    var bare = false
    /// Switches the small keyboard between letters and symbols.
    var layer = false

    init(_ label: String, _ code: Int = -1, upper: String? = nil, width: Double = 1, mod: String? = nil, media: String? = nil, glyph: Glyph? = nil, mods: [String] = [],
         repeats: Bool = false, caps: Bool = false, small: Bool = false, bare: Bool = false, layer: Bool = false) {
        self.label = label; self.code = code; self.upper = upper; self.width = width; self.mod = mod; self.media = media; self.glyph = glyph; self.mods = mods
        self.repeats = repeats; self.caps = caps; self.small = small; self.bare = bare; self.layer = layer
    }

    /// What VoiceOver says.
    var name: String {
        if let glyph { return glyph.spoken }
        if let mod { return ["cmd": "command", "opt": "option", "ctrl": "control"][mod] ?? mod }
        return [" ": "space", "⇥": "tab", "⇪": "caps lock", "⌫": "delete", "←": "left arrow", "→": "right arrow", "↑": "up arrow", "↓": "down arrow", "123": "numbers and symbols", "ABC": "letters"][label] ?? label
    }
}

enum Glyph: String {
    case mic, back, more, keyboard, trackpad, search, mission, apps, brightDown, brightUp, previous, play, next, mute, volumeDown, volumeUp, show, close, fit, lock
    var spoken: String {
        ["back": "return", "search": "Spotlight", "mission": "Mission Control", "brightDown": "brightness down", "brightUp": "brightness up", "play": "play or pause",
         "volumeDown": "volume down", "volumeUp": "volume up"][rawValue] ?? rawValue
    }
}

/// The Mac's ANSI keyboard, every row 14.5 keys wide like the real one.
enum MacLayout {
    private static func row(_ text: String, _ codes: [Int], _ uppers: String = "") -> [KeyDef] {
        let uppers = Array(uppers)
        return text.enumerated().map { i, c in KeyDef(String(c), codes[i], upper: i < uppers.count ? String(uppers[i]) : nil) }
    }
    private static func bare(_ glyph: Glyph, _ code: Int = -1, media: String? = nil, mods: [String] = []) -> KeyDef { KeyDef("", code, width: 1.3, media: media, glyph: glyph, mods: mods, bare: true) }

    static let function = [
        KeyDef("esc", 53, width: 1.5, small: true, bare: true), bare(.brightDown, media: "brightnessDown"), bare(.brightUp, media: "brightnessUp"),
        bare(.mission, 126, mods: ["ctrl"]), bare(.search, 49, mods: ["cmd"]), bare(.previous, media: "previous"), bare(.play, media: "play"), bare(.next, media: "next"),
        bare(.mute, media: "mute"), bare(.volumeDown, media: "volumeDown"), bare(.volumeUp, media: "volumeUp"),
    ]
    static let rows = [
        row("`1234567890-=", [50, 18, 19, 20, 21, 23, 22, 26, 28, 25, 29, 27, 24], "~!@#$%^&*()_+") + [KeyDef("delete", 51, width: 1.5, repeats: true, small: true)],
        [KeyDef("tab", 48, width: 1.5, small: true)] + row("qwertyuiop[]\\", [12, 13, 14, 15, 17, 16, 32, 34, 31, 35, 33, 30, 42], "QWERTYUIOP{}|"),
        [KeyDef("caps lock", width: 1.75, caps: true, small: true)] + row("asdfghjkl;'", [0, 1, 2, 3, 5, 4, 38, 40, 37, 41, 39], "ASDFGHJKL:\"") + [KeyDef("return", 36, width: 1.75, small: true)],
        [KeyDef("shift", width: 2.25, mod: "shift", small: true)] + row("zxcvbnm,./", [6, 7, 8, 9, 11, 45, 46, 43, 47, 44], "ZXCVBNM<>?") + [KeyDef("shift", width: 2.25, mod: "shift", small: true)],
    ]
    /// Left and right of the space bar. The arrows follow it, drawn at half height.
    static let bottom = [
        KeyDef("⌃", mod: "ctrl"), KeyDef("⌥", mod: "opt"), KeyDef("⌘", width: 1.25, mod: "cmd"), KeyDef(" ", 49, width: 6, repeats: true), KeyDef("⌘", width: 1.25, mod: "cmd"), KeyDef("⌥", mod: "opt"),
    ]
    static let left = KeyDef("←", 123, repeats: true), up = KeyDef("↑", 126, repeats: true), down = KeyDef("↓", 125, repeats: true), right = KeyDef("→", 124, repeats: true)

    // The phone-sized keyboard: four rows, each 11 keys wide.
    private static func compactBottom(_ toggle: String) -> [KeyDef] {
        [KeyDef(toggle, width: 1.5, small: true, layer: true), KeyDef("⌃", mod: "ctrl"), KeyDef("⌥", mod: "opt"), KeyDef("⌘", width: 1.25, mod: "cmd"), KeyDef(" ", 49, width: 4, repeats: true), KeyDef("return", 36, width: 2.25, small: true)]
    }
    static let compactLetters = [
        [KeyDef("⇥", 48)] + row("qwertyuiop", [12, 13, 14, 15, 17, 16, 32, 34, 31, 35]),
        [KeyDef("⇪", width: 2, caps: true)] + row("asdfghjkl", [0, 1, 2, 3, 5, 4, 38, 40, 37]),
        [KeyDef("⇧", width: 1.5, mod: "shift")] + row("zxcvbnm", [6, 7, 8, 9, 11, 45, 46]) + [KeyDef("⌫", 51, width: 2.5, repeats: true)],
        compactBottom("123"),
    ]
    static let compactSymbols = [
        [KeyDef("⇥", 48)] + row("1234567890", [18, 19, 20, 21, 23, 22, 26, 28, 25, 29], "!@#$%^&*()"),
        [KeyDef("esc", 53, small: true)] + row("-=[]\\;'`,.", [27, 24, 33, 30, 42, 41, 39, 50, 43, 47], "_+{}|:\"~<>"),
        [KeyDef("⇧", width: 1.5, mod: "shift"), KeyDef("/", 44, upper: "?")] + [left, down, up, right].map { var key = $0; key.width = 1.4; return key } + [KeyDef("⌫", 51, width: 2.9, repeats: true)],
        compactBottom("ABC"),
    ]
}

/// Modifiers work three ways, as on a phone: hold one while pressing a key, tap it once for the next key,
/// or tap it twice to keep it on until it's tapped again.
@Observable final class Keys {
    private(set) var latched: Set<String> = []
    private(set) var locked: Set<String> = []
    private(set) var held: Set<String> = []
    private(set) var caps = false
    @ObservationIgnored private var chorded: Set<String> = []
    @ObservationIgnored private var lastTap: [String: Int] = [:]
    @ObservationIgnored private let emit: (Input) -> Void

    init(emit: @escaping (Input) -> Void) { self.emit = emit }

    func isOn(_ mod: String) -> Bool { latched.contains(mod) || locked.contains(mod) || held.contains(mod) }
    var shifted: Bool { isOn("shift") != caps }

    func modDown(_ mod: String) { held.insert(mod) }
    func modUp(_ mod: String, _ t: Int) {
        held.remove(mod)
        if chorded.remove(mod) != nil { return }
        if locked.contains(mod) { locked.remove(mod) }
        else if latched.contains(mod) { latched.remove(mod); if t - (lastTap[mod] ?? -10_000) < 400 { locked.insert(mod) } }
        else { latched.insert(mod) }
        lastTap[mod] = t
    }
    /// iOS took the touch away: the key wasn't tapped.
    func modCancel(_ mod: String) { held.remove(mod); chorded.remove(mod) }
    func toggleCaps() { caps.toggle() }

    func press(_ key: KeyDef) {
        let on = latched.union(locked).union(held)
        chorded.formUnion(held)
        if let media = key.media { emit(Input(t: "media", s: media)) }
        else if key.code >= 0 {
            let letter = key.label.count == 1 && key.label.first!.isLetter
            var mods = key.mods + on.subtracting(key.mods).sorted()
            if caps, letter, !on.contains("shift") { mods.append("shift") }
            emit(Input(t: "key", k: key.code, m: mods))
        }
        if !latched.isEmpty { latched = [] }        // a new value would redraw every key
    }
}
