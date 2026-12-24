import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import VideoToolbox

/// The Mac's main display as H.264 video, for phones that asked to see it.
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
    struct Viewer { var send: (Data, Bool) -> Void; var acks = false; var gots = false; var sendAudio: ((Data) -> Void)? = nil; var audio = false }

    // The Mac's sound, as Opus. Flags 4 in the frame stream.
    private let sound = DispatchQueue(label: "promptaway.sound", qos: .userInteractive)
    private var encoder: OpusEncoder?
    private var tone = 0.0

    /// Frames on their way to one phone, by capture time, with when each was sent.
    private struct Flight { var sent: [UInt64: (at: Double, bytes: Int)] = [:]; var trips: [(at: Double, rtt: Double)] = []; var shortest = 0.05; var lastTrip = 0.0
        /// The newest real picture sent, and the newest one shown.
        var newest: UInt64 = 0, seen: UInt64 = 0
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
    private var bitRate = 12_000_000.0
    private var second = (start: 0.0, frames: 0, held: 0)
    private var summary = (start: 0.0, frames: 0, held: 0, cuts: 0)
    private var lastCut = 0.0
    static let fastest = 120.0                // macOS sends no more than the display shows: 60 on most Macs
    static let lowest = 1_000_000.0, highest = 24_000_000.0

    private let lock = NSLock()               // guards everything below
    private var viewers: [UUID: Viewer] = [:]
    private var stream: SCStream?
    private var session: VTCompressionSession?
    private var last: CVPixelBuffer?          // a still screen sends no new frames, so a new viewer gets this one
    private var lastSent: CVPixelBuffer?, sends = 0      // for repeats
    private var forceKey = true
    private var width = 0, height = 0, generation = 0
    /// The size the phone asked for, and the share of it sent now. On a slow link a smaller picture keeps it moving:
    /// opening an app changes most of the screen, and at full size that can take seconds through a Tailscale relay.
    private var full = (w: 0, h: 0), scale = 1.0, lastScale = 0.0
    /// Going back up is a test of the link. If it fails, the next try waits twice as long.
    private var upWait = 30.0, wentUp = 0.0
    private var config: SCStreamConfiguration?
    private let frames = DispatchQueue(label: "promptaway.screen", qos: .userInteractive)
    private var testTimer: DispatchSourceTimer?
    /// Where tests draw the pointer.
    var input: InputControl?

    /// Whether the person allowed Promptaway to record the screen. Only they can, in System Settings.
    static var allowed: Bool { InputControl.testing || CGPreflightScreenCaptureAccess() }
    /// Shows macOS's own question on the Mac, once. The answer counts after Promptaway restarts.
    static func ask() { DispatchQueue.main.async { _ = CGRequestScreenCaptureAccess() } }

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
            // Waiting well beyond the shortest round trip means frames are queueing on the way. Send less, now, not in a second.
            // A big frame takes longer to send by itself, which isn't a queue. Nor is a decoder that waited for the next frame:
            // for a phone that only says what it has shown, count from when that next one left.
            let from = viewers[id]?.gots == true ? sent.at : flight.left.first { $0.captured > captured }?.at ?? sent.at
            let queued = now - from - flight.shortest - Double(sent.bytes) * 8 / bitRate
            if queued > max(0.05, flight.shortest * 0.75), now - lastCut > max(0.2, flight.shortest * 2) {
                lastCut = now
                summary.cuts += 1
                // A larger picture that slowed things down at once: back down, and wait longer before the next try.
                if wentUp > 0, now - wentUp < 5 {
                    wentUp = 0
                    upWait = min(upWait * 2, 300)
                    resize(to: scale > 0.75 ? 0.7 : 0.5, now)
                }
                // Straight down to what got through, if that's lower, rather than in steps while the queue grows.
                // A still screen delivers little anyway, so one cut never goes below a third.
                bitRate = max(Self.lowest, bitRate * 0.35, min(bitRate * 0.7, (flight.delivered(now) ?? bitRate) * 0.8))
                if let session { VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitRate)) }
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
    /// that keeps the newest frame then lets the real one go. Five tries at most, so a still screen goes quiet again.
    private func push(after count: Int, tries: Int = 0) {
        frames.asyncAfter(deadline: .now() + 0.04 * pow(2, Double(tries))) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let hidden = self.sends == count && self.flights.values.contains { $0.newest > $0.seen }
            let buffer = hidden ? self.lastSent : nil
            self.lock.unlock()
            guard let buffer else { return }
            self.encode(buffer, again: true)
            if tries < 4 { return self.push(after: count, tries: tries + 1) }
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

    private func start(width wanted: Int) {
        lock.lock(); generation += 1; let mine = generation; lock.unlock()
        if InputControl.testing { return startTest(width: wanted) }
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { [self] content, error in
            guard let display = content?.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content?.displays.first else {
                return log("Screen capture unavailable: \(error?.localizedDescription ?? "no display")")
            }
            lock.lock(); defer { lock.unlock() }
            guard mine == generation, !viewers.isEmpty, stream == nil else { return }
            let w = min(max(640, wanted), 2560) & ~1
            let h = Int((Double(w) * Double(display.height) / Double(display.width)).rounded()) & ~1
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
            let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: self)
            do { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames) } catch { return log("Screen capture failed: \(error)") }
            do { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sound) } catch { log("Sound capture failed: \(error)") }
            guard let session = makeSession(width: w, height: h) else { return log("Video encoder unavailable") }
            self.stream = stream; self.session = session; width = w; height = h; forceKey = true
            self.config = config; full = (w, h); scale = 1
            stream.startCapture { error in if let error { log("Screen capture didn't start: \(error.localizedDescription)") } }
        }
    }

    private func stop() {
        lock.lock()
        generation += 1
        let stream = stream, session = session
        self.stream = nil; self.session = nil; last = nil; lastSent = nil; config = nil
        testTimer?.cancel(); testTimer = nil
        lock.unlock()
        stream?.stopCapture { _ in }
        if let session { frames.async { VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid); VTCompressionSessionInvalidate(session) } }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        log("Screen capture stopped: \(error.localizedDescription)")
        lock.lock(); if self.stream === stream { self.stream = nil }; lock.unlock()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        if type == .audio { if sample.isValid { play { encoder, emit in encoder.add(sample, emit: emit) } }; return }
        guard type == .screen, sample.isValid,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              (info[.status] as? Int).flatMap(SCFrameStatus.init) == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sample) else { return }
        offer(buffer)
    }

    /// A new screen: sent now if there's room, otherwise kept until a phone confirms a frame.
    private func offer(_ buffer: CVPixelBuffer) {
        lock.lock()
        last = buffer
        let room = roomLocked()
        if !room { waiting = true; second.held += 1; summary.held += 1 }
        lock.unlock()
        if room { encode(buffer) }
    }

    private func resend() { lock.lock(); let buffer = last; lock.unlock(); if let buffer { encode(buffer) } }

    /// A made-up screen with the pointer drawn on it, so tests never capture the real one.
    private func startTest(width wanted: Int) {
        let w = min(max(640, wanted), 2560) & ~1, h = (w * 956 / 1470) & ~1
        lock.lock(); defer { lock.unlock() }
        guard let session = makeSession(width: w, height: h) else { return }
        self.session = session; width = w; height = h; forceKey = true
        full = (w, h); scale = 1
        let timer = DispatchSource.makeTimerSource(queue: frames)
        timer.schedule(deadline: .now(), repeating: ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_TEST"] == "busy" ? 1.0 / 60 : 0.1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.lock.lock(); let size = self.sized(self.scale); self.lock.unlock()
            self.drawTest(size.w, size.h)
        }
        timer.resume()
        testTimer = timer
    }

    private func drawTest(_ w: Int, _ h: Int) {
        var buffer: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer) == kCVReturnSuccess, let buffer else { return }
        CVPixelBufferLockBaseAddress(buffer, [])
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
            let p = input?.testPointer ?? CGPoint(x: 0.5, y: 0.5)
            context.setFillColor(CGColor(red: 1, green: 0.76, blue: 0.28, alpha: 1))
            context.fillEllipse(in: CGRect(x: p.x * Double(w) - 14, y: (1 - p.y) * Double(h) - 14, width: 28, height: 28))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        // Between bursts nothing changes, and macOS sends no frames for a still screen.
        let environment = ProcessInfo.processInfo.environment
        if environment["PROMPTAWAY_SCREEN_BURSTS"] != "1" || Int(Date().timeIntervalSince1970) % 12 < 2 { offer(buffer) }
        let samples = ProcessInfo.processInfo.environment["PROMPTAWAY_SCREEN_TEST"] == "busy" ? 800 : 4_800    // one frame's worth
        sound.async { self.play { encoder, emit in encoder.addTone(samples, phase: &self.tone, emit: emit) } }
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
        set(kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: bitRate))
        set(kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: 60))
        set(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue)
        set(kVTCompressionPropertyKey_MaximizePowerEfficiency, kCFBooleanFalse)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: 600))
        VTCompressionSessionPrepareToEncodeFrames(session)
        return session
    }

    /// The picture at [share] of the size asked for, never narrower than 960, which keeps text readable.
    private func sized(_ share: Double) -> (w: Int, h: Int) {
        guard full.w > 0 else { return full }
        let w = min(full.w, max(960, Int(Double(full.w) * share))) & ~1
        return (w, Int((Double(w) * Double(full.h) / Double(full.w)).rounded()) & ~1)
    }

    /// [again]: the same picture as before, only to push the last one out of the phone's decoder.
    private func encode(_ buffer: CVPixelBuffer, again: Bool = false) {
        lock.lock()
        // The capture size changed: a new encoder for it, starting with a key frame, which the phone takes as a new size.
        let bw = CVPixelBufferGetWidth(buffer), bh = CVPixelBufferGetHeight(buffer)
        if let old = session, bw != width || bh != height, let new = makeSession(width: bw, height: bh) {
            frames.async { VTCompressionSessionCompleteFrames(old, untilPresentationTimeStamp: .invalid); VTCompressionSessionInvalidate(old) }
            session = new; width = bw; height = bh; forceKey = true
        }
        let session = session, key = forceKey, w = width, h = height
        if session != nil { forceKey = false }
        let now = Date().timeIntervalSince1970
        let captured = UInt64(now * 1000)
        if !again { adapt(now, session); lastSent = buffer; sends += 1 }
        let count = sends, asks = !flights.isEmpty
        lock.unlock()
        guard let session else { return }
        if !again, asks { push(after: count) }
        let options = key ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: CMTime(seconds: CACurrentMediaTimeSafe(), preferredTimescale: 1_000_000),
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
                if !again { self.flights[id]?.sent[captured] = (sentAt, packet.count); self.flights[id]?.newest = captured }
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
                let next = now - lastCut > 3 ? bitRate * 1.15 : bitRate
                bitRate = min(max(next, Self.lowest), Self.highest)
                if let session { VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitRate)) }
                // A smaller picture when the link carries little, and back to full size once it has been roomy for a while.
                if wentUp > 0, now - wentUp > 20 { wentUp = 0; upWait = 30 }      // the larger picture held up
                if now - lastScale > 3 {
                    if bitRate < 3_000_000, scale > 0.5 { resize(to: scale > 0.75 ? 0.7 : 0.5, now) }
                    else if bitRate >= 9_000_000, scale < 1, now - lastCut > upWait, now - lastScale > 15 { resize(to: scale < 0.6 ? 0.7 : 1, now); wentUp = now }
                }
            }
            second = (now, 0, 0)
        }
        if now - summary.start >= 10 {
            if summary.start > 0 {
                let trip = flights.values.map { " round trip shortest \(Int($0.shortest * 1000)) ms, last \(Int($0.lastTrip * 1000)) ms," }.first ?? ""
                log("Screen: \(summary.frames / 10) frames a second,\(trip) \(summary.held) waited, \(summary.cuts) cuts, \(String(format: "%.1f", bitRate / 1e6)) Mbit/s, \(width)x\(height)")
            }
            summary = (now, 0, 0, 0)
        }
    }

    /// Call with the lock held. ScreenCaptureKit then delivers the new size, and `encode` follows it.
    private func resize(to share: Double, _ now: Double) {
        scale = share; lastScale = now
        let size = sized(share)
        guard let stream, let config, config.width != size.w else { return }
        config.width = size.w; config.height = size.h
        stream.updateConfiguration(config) { error in if let error { log("Screen size didn't change: \(error.localizedDescription)") } }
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
