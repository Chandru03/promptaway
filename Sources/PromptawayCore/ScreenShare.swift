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
/// Pacing: a phone that confirms each frame it has shown (`acks`) is sent a new frame only while few are on their way,
/// so frames never wait in a queue somewhere. How many may be on their way follows the shortest round trip seen,
/// and the bit rate follows how often frames had to wait. Phones that don't confirm get every frame.
final class ScreenShare: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    struct Viewer { var send: (Data, Bool) -> Void; var acks = false; var sendAudio: ((Data) -> Void)? = nil; var audio = false }

    // The Mac's sound, as Opus. Flags 4 in the frame stream.
    private let sound = DispatchQueue(label: "promptaway.sound", qos: .userInteractive)
    private var encoder: OpusEncoder?
    private var tone = 0.0

    /// Frames on their way to one phone, by capture time, with when each was sent.
    private struct Flight { var sent: [UInt64: Double] = [:]; var trips: [(at: Double, rtt: Double)] = []; var shortest = 0.05 }
    private var flights: [UUID: Flight] = [:]
    private var waiting = false               // a newer screen than the last one sent is waiting for room
    private var bitRate = 12_000_000.0
    private var second = (start: 0.0, frames: 0, held: 0)
    private var summary = (start: 0.0, frames: 0, held: 0)
    static let fastest = 120.0                // macOS sends no more than the display shows: 60 on most Macs

    private let lock = NSLock()               // guards everything below
    private var viewers: [UUID: Viewer] = [:]
    private var stream: SCStream?
    private var session: VTCompressionSession?
    private var last: CVPixelBuffer?          // a still screen sends no new frames, so a new viewer gets this one
    private var forceKey = true
    private var width = 0, height = 0, generation = 0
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
        let now = Date().timeIntervalSince1970
        lock.lock()
        guard var flight = flights[id] else { return lock.unlock() }
        if let sent = flight.sent[captured] {
            flight.trips.append((now, now - sent))
            flight.trips.removeAll { now - $0.at > 5 }
            flight.shortest = flight.trips.map(\.rtt).min() ?? flight.shortest
        }
        flight.sent = flight.sent.filter { $0.key > captured }       // shown in order, so anything older is done too
        flights[id] = flight
        let go = waiting && roomLocked()
        if go { waiting = false }
        lock.unlock()
        if go { frames.async { self.resend() } }
    }

    /// Room for one more frame for every phone. Call with the lock held.
    private func roomLocked() -> Bool {
        let now = Date().timeIntervalSince1970
        for (id, var flight) in flights {
            // A frame lost on the way would hold everything up. After a second it no longer counts.
            flight.sent = flight.sent.filter { now - $0.value < 1 }
            flights[id] = flight
            let allowed = max(2, Int((flight.shortest * Self.fastest).rounded(.up)) + 2)
            if flight.sent.count >= allowed { return false }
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
            config.queueDepth = 3
            config.capturesAudio = true
            config.sampleRate = Int(OpusEncoder.rate)
            config.channelCount = OpusEncoder.channels
            config.excludesCurrentProcessAudio = true
            let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: self)
            do { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: frames) } catch { return log("Screen capture failed: \(error)") }
            do { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sound) } catch { log("Sound capture failed: \(error)") }
            guard let session = makeSession(width: w, height: h) else { return log("Video encoder unavailable") }
            self.stream = stream; self.session = session; width = w; height = h; forceKey = true
            stream.startCapture { error in if let error { log("Screen capture didn't start: \(error.localizedDescription)") } }
        }
    }

    private func stop() {
        lock.lock()
        generation += 1
        let stream = stream, session = session
        self.stream = nil; self.session = nil; last = nil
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
        let timer = DispatchSource.makeTimerSource(queue: frames)
        timer.schedule(deadline: .now(), repeating: 0.1)
        timer.setEventHandler { [weak self] in self?.drawTest(w, h) }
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
            let p = input?.testPointer ?? CGPoint(x: 0.5, y: 0.5)
            context.setFillColor(CGColor(red: 1, green: 0.76, blue: 0.28, alpha: 1))
            context.fillEllipse(in: CGRect(x: p.x * Double(w) - 14, y: (1 - p.y) * Double(h) - 14, width: 28, height: 28))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        lock.lock(); last = buffer; lock.unlock()
        encode(buffer)
        sound.async { self.play { encoder, emit in encoder.addTone(4_800, phase: &self.tone, emit: emit) } }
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

    private func encode(_ buffer: CVPixelBuffer) {
        lock.lock()
        let session = session, key = forceKey, w = width, h = height
        if session != nil { forceKey = false }
        let now = Date().timeIntervalSince1970
        let captured = UInt64(now * 1000)
        adapt(now, session)
        lock.unlock()
        guard let session else { return }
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
            for id in self.flights.keys { self.flights[id]?.sent[captured] = sentAt }
            self.lock.unlock()
            all.forEach { $0.send(packet, frame.key) }
        }
    }

    /// Each second: less detail if frames often had to wait, more if none did. Call with the lock held.
    private func adapt(_ now: Double, _ session: VTCompressionSession?) {
        second.frames += 1; summary.frames += 1
        if now - second.start >= 1 {
            if !flights.isEmpty {
                let share = Double(second.held) / Double(max(1, second.frames + second.held))
                let next = share > 0.15 ? bitRate * 0.8 : share == 0 ? bitRate * 1.08 : bitRate
                bitRate = min(max(next, 2_000_000), 24_000_000)
                if let session { VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitRate)) }
            }
            second = (now, 0, 0)
        }
        if now - summary.start >= 10 {
            if summary.start > 0 {
                let trip = flights.values.map(\.shortest).min().map { " shortest round trip \(Int($0 * 1000)) ms," } ?? ""
                log("Screen: \(summary.frames / 10) frames a second,\(trip) \(summary.held) waited, \(String(format: "%.1f", bitRate / 1e6)) Mbit/s")
            }
            summary = (now, 0, 0)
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
