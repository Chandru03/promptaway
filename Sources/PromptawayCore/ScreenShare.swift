import CoreGraphics
import CoreMedia
import CoreText
import Foundation
import ScreenCaptureKit
import VideoToolbox

/// The Mac's main display, or one window (see `OneWindow`), as H.264 video, for phones that asked to see it.
/// Capture runs only while someone watches, and macOS sends frames only when the screen changes, so a still screen costs almost nothing.
///
/// Each frame on the wire: 4-byte length of the rest, 1 byte flags (1 = key frame), 8-byte capture time in ms since 1970,
/// 2-byte width, 2-byte height, then Annex B NAL units. Key frames start with the SPS and PPS. All numbers are big-endian.
///
/// Pacing: a phone that confirms each frame it has shown (`acks`) is sent a new frame only while little is on its way,
/// so frames never wait in a queue somewhere. What may be on its way follows the shortest round trip seen and the bit rate.
/// The bit rate drops at once when round trips grow, which means a queue is forming, as on a Tailscale relay,
/// and rises gently while they stay short. Phones that don't confirm get every frame.
///
/// A phone's decoder may keep the newest frame until another one arrives. So arriving (`got`) and being shown (`ack`) are
/// different things: only arriving says anything about the link, and while something isn't shown yet, a repeat of the same
/// picture follows to push it out. Older phones only say `ack`, and the repeats keep those from stopping the picture too.
final class ScreenShare: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    /// One window instead of the display: the part of the screen to show, in points, and how many pixels wide.
    /// Only windows of [pid] are in the picture, and not those in [hide]. So menus and dialogs show, and other apps never do.
    struct Target: Equatable { var id: CGWindowID, pid: pid_t, rect: CGRect, px: Int, hide: Set<CGWindowID> }
    struct Viewer { var send: (Data, Bool) -> Void; var acks = false; var gots = false; var sendAudio: ((Data) -> Void)? = nil; var audio = false }

    // The Mac's sound, as Opus. Flags 4 in the frame stream.
    private let sound = DispatchQueue(label: "promptaway.sound", qos: .userInteractive)
    private var encoder: OpusEncoder?
    private var tone = 0.0

    /// Frames on their way to one phone, by capture time, with when each was sent.
    private struct Flight { var sent: [UInt64: (at: Double, bytes: Int)] = [:]; var trips: [(at: Double, rtt: Double)] = []; var shortest = 0.05; var lastTrip = 0.0
        /// The newest real picture sent, and the newest one shown.
        var newest: UInt64 = 0, seen: UInt64 = 0
        /// What the link carries, in bits a second, from how long larger frames took to arrive. Small ones say nothing about it.
        var speeds: [(at: Double, rate: Double)] = [], lastArrival = 0.0, bunched = 0
        func carries(_ now: Double) -> Double? {
            let recent = speeds.suffix(9).filter { now - $0.at < 60 }.map(\.rate).sorted()
            return recent.count < 3 ? nil : recent[recent.count / 2]
        }
        mutating func measure(_ sent: (at: Double, bytes: Int), _ now: Double) {
            // Right behind another frame, it took the time since that one arrived. Otherwise, what's beyond an empty trip.
            let behind = lastArrival > sent.at + shortest / 2, took = behind ? now - lastArrival : now - sent.at - shortest
            // Confirmations that come bunched together say nothing by themselves. Their bytes count with the next one.
            if behind, took < 0.008 { bunched += sent.bytes; return }
            let bytes = sent.bytes + (behind ? bunched : 0)
            bunched = 0; lastArrival = now
            guard bytes >= 12_000 else { return }
            speeds.append((now, Double(bytes) * 8 / max(took, 0.004)))
            if speeds.count > 30 { speeds.removeFirst() }
        }
        /// When each recent frame left, repeats included.
        var left: [(captured: UInt64, at: Double)] = []
        var shown: [(at: Double, bytes: Int)] = []
        /// What actually reached the phone in the last second, in bits a second.
        func delivered(_ now: Double) -> Double? {
            guard let first = shown.first, now - first.at > 0.25 else { return nil }
            return Double(shown.reduce(0) { $0 + $1.bytes }) * 8 / (now - first.at)
        }
    }
    private var flights: [UUID: Flight] = [:]
    private var waiting = false               // a newer screen than the last one sent is waiting for room
    private var bitRate = ScreenShare.first
    private var second = (start: 0.0, frames: 0, held: 0)
    private var summary = (start: 0.0, frames: 0, held: 0, cuts: 0)
    private var lastCut = 0.0
    static let fastest = 120.0                // macOS sends no more than the display shows: 60 on most Macs
    static let lowest = 700_000.0, highest = 24_000_000.0, first = 6_000_000.0

    private let lock = NSLock()               // guards everything below
    private var viewers: [UUID: Viewer] = [:]
    private var stream: SCStream?
    private var session: VTCompressionSession?
    private var last: CVPixelBuffer?          // a still screen sends no new frames, so a new viewer gets this one
    private var lastSent: CVPixelBuffer?, sends = 0      // for repeats
    private var forceKey = true
    private var width = 0, height = 0, generation = 0
    /// The size the phone asked for. While a lot moves on a link that can't carry it, frames go out smaller, and once the
    /// screen rests a sharp one follows. Small changes, such as typing, stay sharp.
    private var full = (w: 0, h: 0), movingUntil = 0.0, lastOffer = 0.0
    private var target: Target?, turn = 0, wanted = 1600, displayID = CGMainDisplayID()
    /// Called for each picture from macOS.
    var onPicture: (() -> Void)?
    var testDesktop: TestDesktop?
    private var clocks: [Int: (clock: Double, real: Double)] = [:]
    private var sessions: [Int: VTCompressionSession] = [:]      // by `lane`: the size, and a separate one for movement
    private var lane = 0
    /// The share of the full size used for movement: nearly all of it, less only after the link was truly full, and more again later.
    private static let shares = [0.92, 0.7, 0.5]
    private static func lane(_ w: Int, _ h: Int, moving: Bool) -> Int { (w * 10_000 + h) * 2 + (moving ? 1 : 0) }
    private var rung = 0, lastRung = 0.0
    private var shrink: VTPixelTransferSession?, pools: [Int: CVPixelBufferPool] = [:]
    private let frames = DispatchQueue(label: "promptaway.screen", qos: .userInteractive)
    private var testTimer: DispatchSourceTimer?
    /// The display to show if it isn't the main one, or isn't yet.
    var preferred: () -> CGDirectDisplayID? = { nil }
    /// macOS ended the capture, for example because the display went away.
    var onStopped: () -> Void = {}
    /// Where tests draw the pointer.
    var input: InputControl?

    /// Whether the person allowed Promptaway to record the screen. Only they can, in System Settings.
    static var allowed: Bool { InputControl.testing || CGPreflightScreenCaptureAccess() }
    /// Shows macOS's own question on the Mac, once. The answer counts after Promptaway restarts.
    static func ask() { DispatchQueue.main.async { _ = CGRequestScreenCaptureAccess() } }

    var hasPicture: Bool { lock.lock(); defer { lock.unlock() }; return last != nil }

    func add(width wanted: Int, _ viewer: Viewer) -> UUID {
        let id = UUID()
        lock.lock()
        viewers[id] = viewer
        if viewer.acks { flights[id] = Flight() }
        let first = viewers.count == 1
        forceKey = true
        lock.unlock()
        if first { start(width: wanted) } else { frames.async { self.resend() } }
        return id
    }

    func remove(_ id: UUID) {
        lock.lock()
        viewers[id] = nil
        flights[id] = nil
        let none = viewers.isEmpty
        lock.unlock()
        if none { stop() }
    }

    /// After frames were skipped on a slow connection, the picture can only continue from a key frame.
    func needKey() { lock.lock(); forceKey = true; lock.unlock(); frames.asyncAfter(deadline: .now() + 0.25) { self.resend() } }

    /// The phone wants the Mac's sound, or no longer does.
    func setAudio(_ id: UUID, _ on: Bool) { lock.lock(); viewers[id]?.audio = on; lock.unlock() }

    private func hearing() -> [(Data) -> Void] {
        lock.lock(); defer { lock.unlock() }
        return viewers.values.filter(\.audio).compactMap(\.sendAudio)
    }

    /// Runs on `sound`.
    private func play(_ add: (OpusEncoder, (Data) -> Void) -> Void) {
        let ears = hearing()
        guard !ears.isEmpty else { encoder = nil; return }
        if encoder == nil { encoder = OpusEncoder() }
        guard let encoder else { return }
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        add(encoder) { opus in
            var packet = Data(capacity: opus.count + 17)
            withUnsafeBytes(of: UInt32(opus.count + 13).bigEndian) { packet.append(contentsOf: $0) }
            packet.append(4)
            withUnsafeBytes(of: now.bigEndian) { packet.append(contentsOf: $0) }
            packet.append(contentsOf: [0, 0, 0, 0])
            packet.append(opus)
            ears.forEach { $0(packet) }
        }
    }

    /// The phone has shown the frame captured at [captured] ms.
    func ack(_ id: UUID, _ captured: UInt64) {
        lock.lock()
        let seen = flights[id]?.seen ?? 0
        flights[id]?.seen = max(seen, captured)
        let gots = viewers[id]?.gots == true
        lock.unlock()
        if !gots { arrived(id, captured) }
    }

    /// The frame captured at [captured] ms has reached the phone, shown or not.
    func arrived(_ id: UUID, _ captured: UInt64) {
        let now = Date().timeIntervalSince1970
        lock.lock()
        guard var flight = flights[id] else { return lock.unlock() }
        if let sent = flight.sent[captured] {
            let rtt = now - sent.at
            flight.trips.append((now, rtt))
            flight.trips.removeAll { now - $0.at > 10 }
            flight.shortest = flight.trips.map(\.rtt).min() ?? flight.shortest
            flight.lastTrip = rtt
            flight.measure(sent, now)
            // Waiting well beyond the shortest round trip means frames are queueing on the way. Send less, now, not in a second.
            // A big frame takes longer to send by itself, which isn't a queue. Nor is a decoder that waited for the next frame:
            // for a phone that only says what it has shown, count from when that next one left.
            let from = viewers[id]?.gots == true ? sent.at : flight.left.first { $0.captured > captured }?.at ?? sent.at
            let queued = now - from - flight.shortest - Double(sent.bytes) * 8 / bitRate
            // A relay's trips swing by 90 ms by themselves. That's a queue only if the link is busy, or the wait is really long.
            let busy = flight.carries(now).map { (flight.delivered(now) ?? 0) > $0 * 0.5 } ?? true
            if queued > (busy ? max(0.05, flight.shortest * 0.75) : 0.3), now - lastCut > max(0.2, flight.shortest * 2) {
                lastCut = now
                summary.cuts += 1
                if lane % 2 == 1, now - lastRung > 0.4 { rung = min(rung + 1, Self.shares.count - 1); lastRung = now }
                // Down to a little less than the link carries, if that's known. What was sent lately says nothing: a still screen needs little.
                bitRate = max(Self.lowest, min(bitRate * 0.8, flight.carries(now).map { max($0 * 0.75, bitRate * 0.35) } ?? bitRate * 0.7))
                if let session { tune(session) }
            }
        }
        let done = flight.sent.filter { $0.key <= captured }          // in order, so anything older is done too
        flight.sent = flight.sent.filter { $0.key > captured }
        flight.shown.append((now, done.values.reduce(0) { $0 + $1.bytes }))
        flight.shown.removeAll { now - $0.at > 1 }
        flights[id] = flight
        let go = waiting && roomLocked()
        if go { waiting = false }
        lock.unlock()
        if go { frames.async { self.resend() } }
    }

    /// Soon after a frame, if no other followed and it isn't shown yet, sends the same picture again. It's tiny, and a decoder
    /// that keeps the newest frame then lets the real one go. It stops once that's shown, or after about 6 seconds.
    private func push(after count: Int, tries: Int = 0) {
        frames.asyncAfter(deadline: .now() + 0.04 * pow(2, Double(min(tries, 4)))) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let hidden = self.sends == count && self.flights.values.contains { $0.newest > $0.seen }
            let rests = self.sends == count && self.lane % 2 == 1
            let sharpen = rests && Date().timeIntervalSince1970 - self.lastOffer > 0.35 && !self.waiting
            if sharpen { self.movingUntil = 0 }
            let buffer = hidden || rests ? self.lastSent : nil
            self.lock.unlock()
            guard let buffer else { return }
            if sharpen { return self.encode(buffer) }       // the screen rests: the same picture, at full size
            if !hidden { return self.push(after: count, tries: min(tries + 1, 12)) }
            self.encode(buffer, again: true)
            if tries < 12 { return self.push(after: count, tries: tries + 1) }
            // Two seconds later it should be on the phone's screen. If it isn't, the phone is showing something old.
            self.frames.asyncAfter(deadline: .now() + 2) {
                self.lock.lock()
                let stale = self.sends == count && self.flights.values.contains { $0.newest > $0.seen }
                self.lock.unlock()
                if stale { log("Screen: the phone still hasn't shown the newest picture") }
            }
        }
    }

    /// A frame the connection skipped never arrives, so it isn't waited for.
    func forget(_ id: UUID, _ captured: UInt64) {
        lock.lock()
        flights[id]?.sent[captured] = nil
        let go = waiting && roomLocked()
        if go { waiting = false }
        lock.unlock()
        if go { frames.async { self.resend() } }
    }

    /// Room for one more frame for every phone. Call with the lock held.
    private func roomLocked() -> Bool {
        let now = Date().timeIntervalSince1970
        for (id, var flight) in flights {
            // The connection is TCP, so frames are late rather than lost. Only a phone that stopped answering is given up on.
            flight.sent = flight.sent.filter { now - $0.value.at < 5 }
            flights[id] = flight
            guard !flight.sent.isEmpty else { continue }
            // Until it's known what the link carries, two at a time, so the first round trips aren't measured through a queue.
            let known = flight.delivered(now) != nil
            let allowed = known ? max(2, Int((flight.shortest * Self.fastest).rounded(.up)) + 2) : 2
            // And no more bytes than the link carries in one round trip, plus a little, so nothing piles up in between.
            let bytes = flight.sent.values.reduce(0) { $0 + $1.bytes }
            let budget = max(48_000, Int(bitRate / 8 * (flight.shortest * 1.5 + 0.05)))
            if flight.sent.count >= allowed || bytes >= budget { return false }
            // Above all, nothing new while the oldest frame on its way is late: then it's queueing somewhere, and more would only wait
            // behind it. This keeps the picture within about one round trip of the Mac, whatever the network does.
            if let oldest = flight.sent.values.map(\.at).min(), now - oldest > flight.shortest + 0.1 { return false }
        }
        return true
    }

    // MARK: Capture

    private func start(width: Int) {
        lock.lock(); generation += 1; let mine = generation; wanted = min(max(640, width), 2560) & ~1; lock.unlock()
        if InputControl.testing { return startTest() }
        find(mine, tries: 10)
    }

    private func find(_ mine: Int, tries: Int) {
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [self] content, error in
            // A display that was just added takes a moment to be listed here.
            if let preferred = preferred(), tries > 0, content?.displays.contains(where: { $0.displayID == preferred }) != true {
                return frames.asyncAfter(deadline: .now() + 0.2) { self.find(mine, tries: tries - 1) }
            }
            lock.lock(); defer { lock.unlock() }
            guard mine == generation, !viewers.isEmpty, stream == nil else { return }
            guard let content, let shot = shot(content) else { return log("Screen capture unavailable: \(error?.localizedDescription ?? "no display")") }
            let stream = SCStream(filter: shot.filter, configuration: shot.config, delegate: self)
            do { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames) } catch { return log("Screen capture failed: \(error)") }
            do { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sound) } catch { log("Sound capture failed: \(error)") }
            bitRate = Self.first; lastCut = 0; rung = 0; clocks = [:]
            guard resize(shot.config.width, shot.config.height) else { return log("Video encoder unavailable") }
            self.stream = stream
            stream.startCapture { error in if let error { log("Screen capture didn't start: \(error.localizedDescription)") } }
        }
    }

    /// What to capture for the current target. Call with the lock held.
    private func shot(_ content: SCShareableContent) -> (filter: SCContentFilter, config: SCStreamConfiguration)? {
        let place = target.map { MacDesktop.displayID(for: $0.rect) } ?? preferred() ?? CGMainDisplayID()
        guard let display = content.displays.first(where: { $0.displayID == place }) ?? content.displays.first else { return nil }
        displayID = display.displayID
        guard let target else {
            return (SCContentFilter(display: display, excludingWindows: []), configuration(wanted, Int((Double(wanted) * Double(display.height) / Double(display.width)).rounded()) & ~1))
        }
        let filter = SCContentFilter(display: display, including: content.applications.filter { $0.processID == target.pid },
                                     exceptingWindows: content.windows.filter { target.hide.contains($0.windowID) })
        filter.includeMenuBar = false
        return (filter, configuration(target))
    }

    private func configuration(_ w: Int, _ h: Int) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        config.width = w
        config.height = h
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(Self.fastest))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.showsCursor = true
        config.queueDepth = 5                 // two are kept: the newest, and the one last sent
        config.capturesAudio = true
        config.sampleRate = Int(OpusEncoder.rate)
        config.channelCount = OpusEncoder.channels
        config.excludesCurrentProcessAudio = true
        return config
    }

    private func configuration(_ target: Target) -> SCStreamConfiguration {
        let size = Self.pixels(target), config = configuration(size.w, size.h), display = CGDisplayBounds(displayID)
        config.sourceRect = target.rect.offsetBy(dx: -display.minX, dy: -display.minY)
        return config
    }

    static func pixels(_ target: Target) -> (w: Int, h: Int) {
        let w = min(max(320, target.px), 2560) & ~1
        return (w, max(2, Int((Double(w) * target.rect.height / target.rect.width).rounded()) & ~1))
    }

    /// Another window, or nil for the whole screen again. The connection, the sound and the pacing carry on. Only the picture changes.
    func show(_ new: Target?) {
        lock.lock()
        let old = target
        guard new != old else { return lock.unlock() }
        target = new; turn += 1
        let mine = turn
        if InputControl.testing {
            if testTimer != nil { let size = testSize(); _ = resize(size.w, size.h) }
            return lock.unlock()
        }
        guard let stream else { return lock.unlock() }          // not started yet, and then it starts with this
        if let new, let old, new.id == old.id, new.hide == old.hide, MacDesktop.displayID(for: new.rect) == displayID {
            // It moved or changed its size, or a menu sticks out.
            let config = configuration(new)
            if (config.width, config.height) != full { _ = resize(config.width, config.height) }
            lock.unlock()
            return stream.updateConfiguration(config) { error in if let error { log("The picture couldn't follow the window: \(error.localizedDescription)") } }
        }
        lock.unlock()
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: false) { [self] content, error in
            lock.lock()
            guard mine == turn, self.stream === stream, let content, let shot = shot(content), resize(shot.config.width, shot.config.height) else { return lock.unlock() }
            lock.unlock()
            // What to show first, then which part. So nothing of another app is ever in the picture of a window. Pictures of the old size are dropped.
            stream.updateContentFilter(shot.filter) { error in
                if let error { log("The picture couldn't change: \(error.localizedDescription)") }
                stream.updateConfiguration(shot.config) { error in if let error { log("The picture couldn't change: \(error.localizedDescription)") } }
            }
        }
    }

    /// Asks macOS for the same picture again, after the Mac was unlocked.
    func refresh() {
        lock.lock(); let now = target; target = nil; lock.unlock()
        if let now { show(now) }
    }

    /// Gets ready for pictures of another size, or of something else. Call with the lock held.
    private func resize(_ w: Int, _ h: Int) -> Bool {
        last = nil; lastSent = nil; movingUntil = 0; forceKey = true; waiting = false
        if session != nil, full == (w, h), lane == Self.lane(w, h, moving: false) { return true }
        guard let made = makeSession(width: w, height: h) else { return false }
        let old = Array(sessions.values)
        session = made; width = w; height = h; full = (w, h); lane = Self.lane(w, h, moving: false); sessions = [lane: made]; pools = [:]
        frames.async { old.forEach(Self.end) }
        return true
    }

    private static func end(_ session: VTCompressionSession) { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid); VTCompressionSessionInvalidate(session) }

    private func stop() {
        lock.lock()
        generation += 1
        let stream = stream, old = Array(sessions.values)
        self.stream = nil; self.session = nil; last = nil; lastSent = nil; sessions = [:]; pools = [:]
        testTimer?.cancel(); testTimer = nil
        lock.unlock()
        stream?.stopCapture { _ in }
        frames.async { old.forEach(Self.end) }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        log("Screen capture stopped: \(error.localizedDescription)")
        lock.lock(); let ours = self.stream === stream; if ours { self.stream = nil }; lock.unlock()
        if ours { onStopped() }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { if sample.isValid { play { encoder, emit in encoder.add(sample, emit: emit) } }; return }
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              (info[.status] as? Int).flatMap(SCFrameStatus.init) == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        offer(buffer)
        onPicture?()
    }

    /// A new screen: sent now if there's room, otherwise kept until a phone confirms a frame.
    private func offer(_ buffer: CVPixelBuffer) {
        lock.lock()
        // From before the picture changed to something else.
        guard (CVPixelBufferGetWidth(buffer), CVPixelBufferGetHeight(buffer)) == full else { return lock.unlock() }
        if last == nil, preferred() != nil { LidKeeper.note("the first picture of the screen is here") }
        last = buffer
        lastOffer = Date().timeIntervalSince1970
        let room = roomLocked()
        if !room { waiting = true; second.held += 1; summary.held += 1 }
        lock.unlock()
        if room { encode(buffer) }
    }

    private func resend() { lock.lock(); let buffer = last; lock.unlock(); if let buffer { encode(buffer) } }

    /// A made-up screen with the pointer drawn on it, so tests never capture the real one.
    private func startTest() {
        lock.lock(); defer { lock.unlock() }
        bitRate = Self.first; lastCut = 0; rung = 0; clocks = [:]
        let size = testSize()
        guard resize(size.w, size.h) else { return }
        let timer = DispatchSource.makeTimerSource(queue: frames)
        timer.schedule(deadline: .now(), repeating: ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_TEST"] != "1" ? 1.0 / 60 : 0.1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); let size = self.full, target = self.target; self.lock.unlock()
            self.drawTest(size.w, size.h, target)
        }
        timer.resume()
        testTimer = timer
    }

    private func testSize() -> (w: Int, h: Int) { target.map(Self.pixels) ?? (wanted, (wanted * 956 / 1470) & ~1) }

    private var testDrawn: (target: Target?, pointer: CGPoint, key: Int)?

    private func drawTest(_ w: Int, _ h: Int, _ target: Target?) {
        if let testDesktop { return drawDesktop(testDesktop, w, h, target) }
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        let environment = ProcessInfo.processInfo.environment
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.setFillColor(CGColor(red: 0.08, green: 0.1, blue: 0.2, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            context.setStrokeColor(CGColor(red: 0.3, green: 0.35, blue: 0.55, alpha: 1)); context.setLineWidth(2)
            for x in stride(from: 0, to: w, by: w / 12) { context.stroke(CGRect(x: x, y: 0, width: 1, height: h)) }
            for y in stride(from: 0, to: h, by: h / 8) { context.stroke(CGRect(x: 0, y: y, width: w, height: 1)) }
            // PROMPTAWAY_SCREEN_TEST=busy: a screen that changes everywhere, like a video playing, so tests can fill a slow link.
            // PROMPTAWAY_SCREEN_BURSTS=1: only for 2 seconds in every 12, like opening an app now and then.
            let bursts = ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_BURSTS"] == "1"
            if ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_TEST"] == "busy", !bursts || Int(Date().timeIntervalSince1970) % 12 < 2 {
                for _ in 0..<400 {
                    context.setFillColor(CGColor(red: .random(in: 0...1), green: .random(in: 0...1), blue: .random(in: 0...1), alpha: 1))
                    context.fill(CGRect(x: .random(in: 0..<w), y: .random(in: 0..<h), width: 6 + .random(in: 0..<40), height: 6 + .random(in: 0..<40)))
                }
            }
            // PROMPTAWAY_SCREEN_TEST=apps: every 6 seconds a window of text opens over 0.3 s, then scrolls for a second.
            if environment["PROMPTAWAY_SCREEN_TEST"] == "apps" {
                let clock = Date().timeIntervalSince1970, t = clock.truncatingRemainder(dividingBy: 6), page = Int(clock / 6)
                let grown = 0.6 + 0.4 * min(t / 0.3, 1), ww = Double(w) * 0.8 * grown, wh = Double(h) * 0.85 * grown, line = Double(h) / 46
                let window = CGRect(x: (Double(w) - ww) / 2, y: (Double(h) - wh) / 2, width: ww, height: wh)
                context.setFillColor(CGColor(red: 0.97, green: 0.97, blue: 0.99, alpha: 1)); context.fill(window); context.clip(to: window)
                let scrolled = min(max(t - 0.6, 0), 1) * line * 24, font = CTFontCreateWithName("Helvetica" as CFString, line * 0.62 * grown, nil)
                for row in 0..<74 {
                    let text = (0..<11).map { String(((page &* 7919 &+ row &* 104_729 &+ $0 &* 1_299_709) & 0xFFFFFF) &+ 4096, radix: 36) }.joined(separator: " ")
                    let shade = Double((row * 37 + page) % 5) * 0.12
                    let made = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: shade, green: 0.15, blue: 0.6 - shade, alpha: 1)]))
                    context.textPosition = CGPoint(x: window.minX + 24, y: window.maxY - Double(row + 1) * line * grown + scrolled)
                    CTLineDraw(made, context)
                }
                context.resetClip()
            }
            let p = input?.testPointer ?? CGPoint(x: 0.5, y: 0.5)
            context.setFillColor(CGColor(red: 1, green: 0.76, blue: 0.28, alpha: 1))
            context.fillEllipse(in: CGRect(x: p.x * Double(w) - 14, y: (1 - p.y) * Double(h) - 14, width: 28, height: 28))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        // Between bursts nothing changes, and macOS sends no frames for a still screen.
        if environment["PROMPTAWAY_SCREEN_TEST"] == "apps" { if Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 6) < 1.7 { offer(buffer) } }
        else if environment["PROMPTAWAY_SCREEN_BURSTS"] != "1" || Int(Date().timeIntervalSince1970) % 12 < 2 { offer(buffer) }
        let samples = environment["PROMPTAWAY_SCREEN_TEST"] != "1" ? 800 : 4_800    // one frame's worth
        sound.async { self.play { encoder, emit in encoder.addTone(samples, phase: &self.tone, emit: emit) } }
    }

    /// The made-up desktop. Like macOS, it gives a picture only when something changed.
    private func drawDesktop(_ desktop: TestDesktop, _ w: Int, _ h: Int, _ target: Target?) {
        sound.async { self.play { encoder, emit in encoder.addTone(800, phase: &self.tone, emit: emit) } }
        let pointer = input?.testPoint ?? .zero, key = desktop.windows().map { "\($0)" }.joined().hashValue
        lock.lock(); let fresh = last == nil; lock.unlock()
        if !fresh, !TestDesktop.moving, let drawn = testDrawn, drawn.target == target, drawn.pointer == pointer, drawn.key == key { return }
        testDrawn = (target, pointer, key)
        var made: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made) == kCVReturnSuccess, let buffer = made else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                   space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            desktop.draw(context, w, h, target, pointer: pointer)
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        offer(buffer)
        onPicture?()
    }

    // MARK: Encoding

    private func makeSession(width: Int, height: Int) -> VTCompressionSession? {
        var session: VTCompressionSession?
        let spec = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        guard VTCompressionSessionCreate(allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_H264,
                                         encoderSpecification: spec, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                         outputCallback: nil, refcon: nil, compressionSessionOut: &session) == noErr, let session else { return nil }
        let set = { (key: CFString, value: CFTypeRef) in VTSessionSetProperty(session, key: key, value: value) }
        set(kVTCompressionPropertyKey_RealTime, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_ConstrainedHigh_AutoLevel)
        set(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse)
        limit(session, bitRate)       // new, so it has no frames yet
        set(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: 60))
        set(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_MaximizePowerEfficiency, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: 600))
        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }

    /// Sets the bit rate. Never call it with the lock held: the encoder may finish a frame first, and that needs the lock.
    /// [share]: less for the first sharp picture after movement, so it doesn't hold up the sound. Repeats then refine it.
    private func limit(_ session: VTCompressionSession, _ rate: Double, _ share: Double = 1) {
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: rate * share))
    }
    /// The same, soon, and safe to call with the lock held.
    private func tune(_ session: VTCompressionSession) {
        let rate = bitRate
        frames.async { [weak self] in self?.limit(session, rate) }
    }

    /// How much of the screen differs between two pictures, 0 to 1, from about 9,000 points spread over it. Takes well under a millisecond.
    static func changed(_ a: CVPixelBuffer, _ b: CVPixelBuffer) -> Double {
        let h = CVPixelBufferGetHeight(a)
        guard a !== b else { return 0 }
        guard h == CVPixelBufferGetHeight(b), CVPixelBufferGetWidth(a) == CVPixelBufferGetWidth(b) else { return 1 }
        CVPixelBufferLockBaseAddress(a, .readOnly); CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(a, .readOnly); CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let planar = CVPixelBufferIsPlanar(a)
        guard let pa = planar ? CVPixelBufferGetBaseAddressOfPlane(a, 0) : CVPixelBufferGetBaseAddress(a),
              let pb = planar ? CVPixelBufferGetBaseAddressOfPlane(b, 0) : CVPixelBufferGetBaseAddress(b) else { return 1 }
        let ra = planar ? CVPixelBufferGetBytesPerRowOfPlane(a, 0) : CVPixelBufferGetBytesPerRow(a), rb = planar ? CVPixelBufferGetBytesPerRowOfPlane(b, 0) : CVPixelBufferGetBytesPerRow(b)
        let wide = CVPixelBufferGetWidth(a) * (planar ? 1 : 4), across = max(1, wide / 118), down = max(1, h / 77)
        var points = 0, differ = 0
        for y in stride(from: down / 2, to: h, by: down) {
            // Shifted from row to row, so straight lines of text or window edges don't fall between the points.
            for x in stride(from: (y * 7) % across, to: wide, by: across) {
                points += 1
                if abs(Int(pa.load(fromByteOffset: y * ra + x, as: UInt8.self)) - Int(pb.load(fromByteOffset: y * rb + x, as: UInt8.self))) > 10 { differ += 1 }
            }
        }
        return points == 0 ? 0 : Double(differ) / Double(points)
    }

    private static let trial = InputControl.testing ? ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_MOTION"].flatMap(Double.init) : nil
    /// The width for this moment, and whether it's for movement the link has to work for. Call with the lock held.
    private func wide(_ now: Double) -> (width: Int, moving: Bool) {
        // Small frames make a fast link look slower than it is, so above 6 Mbit/s a queue must have shown up too.
        // Until the link is known, it's taken for a slow one.
        let link = flights.values.compactMap { $0.carries(now) }.min() ?? 0
        guard now < movingUntil, !flights.isEmpty, link < 6_000_000 || (link < 12_000_000 && now - lastCut < 60) else { return (full.w, false) }
        return (min(full.w, max(960, Int(Double(full.w) * (Self.trial ?? Self.shares[rung])))) & ~1, true)
    }

    /// Makes [buffer] smaller on the graphics hardware. Runs on `frames`.
    private func shrunk(_ buffer: CVPixelBuffer, _ w: Int, _ h: Int) -> CVPixelBuffer? {
        let size = w * 10_000 + h
        if shrink == nil { VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &shrink) }
        if pools[size] == nil {
            let kind: [CFString: Any] = [kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h, kCVPixelBufferPixelFormatTypeKey: CVPixelBufferGetPixelFormatType(buffer), kCVPixelBufferIOSurfacePropertiesKey: [:]]
            CVPixelBufferPoolCreate(nil, nil, kind as CFDictionary, &pools[size])
        }
        var small: CVPixelBuffer?
        guard let shrink, let pool = pools[size], CVPixelBufferPoolCreatePixelBuffer(nil, pool, &small) == kCVReturnSuccess, let small,
              VTPixelTransferSessionTransferImage(shrink, from: buffer, to: small) == noErr else { return nil }
        return small
    }

    /// [again]: the same picture as before, only to push the last one out of the phone's decoder.
    private func encode(_ picture: CVPixelBuffer, again: Bool = false) {
        lock.lock()
        guard session != nil, full.w > 0 else { return lock.unlock() }
        // A lot moved since the last picture: this one and the next go out smaller, if the link needs that.
        if !again, let before = lastSent, Self.changed(picture, before) > 0.04 {
            let now = Date().timeIntervalSince1970
            if now > movingUntil, rung > 0, now - lastRung > 5 { rung -= 1; lastRung = now }      // a new movement: try a larger size
            movingUntil = now + 0.8
        }
        // Another size means another encoder, starting with a key frame, which the phone takes as the new size.
        var buffer = picture
        var switched = false
        let now = Date().timeIntervalSince1970, wish = again ? (width: width, moving: lane % 2 == 1) : wide(now)
        let bw = wish.width, bh = Int((Double(bw) * Double(full.h) / Double(full.w)).rounded()) & ~1
        if bw != full.w { if let small = shrunk(picture, bw, bh) { buffer = small } }
        let aw = CVPixelBufferGetWidth(buffer), ah = CVPixelBufferGetHeight(buffer)
        // Movement has its own encoder. One that has rested has bits saved up, and would spend them on a single huge frame.
        let wanted = Self.lane(aw, ah, moving: wish.moving)
        if wanted != lane, let next = sessions[wanted] ?? makeSession(width: aw, height: ah) {
            switched = true
            sessions[wanted] = next; lane = wanted; session = next; width = aw; height = ah; forceKey = true
        }
        let session = session, key = forceKey, w = width, h = height
        if session != nil { forceKey = false }
        let captured = UInt64(now * 1000)
        if !again {
            adapt(now, session); lastSent = picture; sends += 1
            // Already now, because at a low bit rate the encoder may drop the frame itself. Then a repeat takes its place.
            for id in flights.keys { flights[id]?.newest = captured }
        }
        let count = sends, asks = !flights.isEmpty, rate = bitRate, share = wish.moving ? 1.0 : 0.4, lane = lane
        lock.unlock()
        guard let session else { return }
        if switched { limit(session, rate, share) }
        // Each encoder's own clock. It gives a frame the bits for the time since the last one, so while things move, a wait would make
        // a huge frame, which causes the next wait, and so on. There a pause counts for a 30th of a second at most. A rest counts
        // in full, so what a sharp picture cost is paid off before the next movement. Only `frames` runs this.
        let real = CACurrentMediaTimeSafe(), before = clocks[lane] ?? (clock: 1.0, real: real)
        let gap = max(real - before.real, 0.001)
        let clock = before.clock + (wish.moving ? min(gap, switched ? 0.12 : 1.0 / 30) : gap)
        clocks[lane] = (clock, real)
        let at = clock
        if !again, asks { push(after: count) }
        let options = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: CMTime(seconds: at, preferredTimescale: 1_000_000),
                                        duration: .invalid, frameProperties: options, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard status == noErr, let sample, let self, let frame = Self.annexB(sample) else { return }
            var packet = Data(capacity: frame.data.count + 17)
            func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.bigEndian) { packet.append(contentsOf: $0) } }
            put(UInt32(frame.data.count + 13))
            packet.append(frame.key ? 1 : 0)
            put(captured)
            put(UInt16(w)); put(UInt16(h))
            packet.append(frame.data)
            let sentAt = Date().timeIntervalSince1970
            self.lock.lock()
            let all = Array(self.viewers.values)
            for id in self.flights.keys {
                self.flights[id]?.left.append((captured, sentAt))
                self.flights[id]?.left.removeAll { sentAt - $0.at > 6 }
                // Repeats aren't waited for: they're tiny, and one may stay in the decoder.
                if !again { self.flights[id]?.sent[captured] = (sentAt, packet.count) }
            }
            self.lock.unlock()
            all.forEach { $0.send(packet, frame.key) }
        }
    }

    /// Each second: more detail while round trips have stayed short for a while. Frames held back don't count against it:
    /// that's pacing doing its job, and cutting for it would feed on itself. Call with the lock held.
    private func adapt(_ now: Double, _ session: VTCompressionSession?) {
        second.frames += 1; summary.frames += 1
        if now - second.start >= 1 {
            if !flights.isEmpty {
                // Up again while calm, but not beyond what the link carries, or the next app that opens would clog it.
                let carries = flights.values.compactMap { $0.carries(now) }.min()
                // Frames that are small for the link make it look slower than it is. So while they fill the bit rate without a queue,
                // it may go past that estimate. A resting screen proves nothing, and only goes up to it.
                let filled = flights.values.contains { ($0.delivered(now) ?? 0) > bitRate * 0.5 }
                let most = min(Self.highest, filled ? Self.highest : max(bitRate, carries.map { $0 * 0.9 } ?? Self.highest))
                if now - lastCut > 1.5 { bitRate = min(max(bitRate * (filled ? 1.3 : 1.15), Self.lowest), most) }
                if let session { tune(session) }
            }
            second = (now, 0, 0)
        }
        if now - summary.start >= 10 {
            if summary.start > 0 {
                let link = flights.values.compactMap { $0.carries(now) }.min().map { String(format: ", link %.1f", $0 / 1e6) } ?? ""
                let trip = flights.values.map { " round trip shortest \(Int($0.shortest * 1000)) ms, last \(Int($0.lastTrip * 1000)) ms," }.first ?? ""
                log("Screen: \(summary.frames / 10) frames a second,\(trip) \(summary.held) waited, \(summary.cuts) cuts, \(String(format: "%.1f", bitRate / 1e6)) Mbit/s\(link), \(width)x\(height)")
            }
            summary = (now, 0, 0, 0)
        }
    }

    /// The encoder writes NAL units with length prefixes. Decoders on phones want start codes, and the parameter sets in band.
    static func annexB(_ sample: CMSampleBuffer) -> (data: Data, key: Bool)? {
        guard let block = CMSampleBufferGetDataBuffer(sample) else { return nil }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let key = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool != true
        let start: [UInt8] = [0, 0, 0, 1]
        var out = Data()
        if key, let format = CMSampleBufferGetFormatDescription(sample) {
            var count = 0
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: nil)
            for index in 0..<count {
                var pointer: UnsafePointer<UInt8>?, size = 0
                if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr, let pointer {
                    out.append(contentsOf: start); out.append(pointer, count: size)
                }
            }
        }
        var length = 0, pointer: UnsafeMutablePointer<CChar>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr, let pointer else { return nil }
        var offset = 0
        while offset + 4 <= length {
            let size = pointer.advanced(by: offset).withMemoryRebound(to: UInt8.self, capacity: 4) { p in (0..<4).reduce(0) { $0 << 8 | Int(p[$1]) } }
            offset += 4
            guard size > 0, offset + size <= length else { break }
            out.append(contentsOf: start)
            pointer.advanced(by: offset).withMemoryRebound(to: UInt8.self, capacity: size) { out.append($0, count: size) }
            offset += size
        }
        return (out, key)
    }
}

private func CACurrentMediaTimeSafe() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
