import AVFoundation
import AudioToolbox
import CoreAudio
import VideoToolbox
import os

/// Turns the Mac's H.264 into pictures on the phone's video hardware. Each one is handed over the moment it's decoded.
final class Decoder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "promptaway.decoder", qos: .userInteractive)
    private let show: (CMSampleBuffer, UInt64) -> Void, broken: () -> Void
    // Used only on `queue`.
    private var session: VTDecompressionSession?, format: CMVideoFormatDescription?, sets: [Data] = [], closed = false

    init(show: @escaping (CMSampleBuffer, UInt64) -> Void, broken: @escaping () -> Void) { self.show = show; self.broken = broken }
    deinit { if let session { VTDecompressionSessionInvalidate(session) } }

    func add(_ data: Data, key: Bool, captured: UInt64) { queue.async { [weak self] in self?.decode(data, key, captured) } }
    func close() { queue.async { [self] in closed = true; if let session { VTDecompressionSessionInvalidate(session) }; session = nil } }

    private func decode(_ data: Data, _ key: Bool, _ captured: UInt64) {
        guard !closed else { return }
        let units = NAL.split(data)
        if key {
            let found = units.filter { NAL.kind($0) == NAL.sps } + units.filter { NAL.kind($0) == NAL.pps }
            // The size can change with any key frame. The parameter sets say so.
            if found != sets || session == nil, !prepare(found) { return fail("setup", 0) }
        }
        guard let session, let format else { return }           // nothing can be shown before the first key frame
        let picture = NAL.joined(units)
        guard !picture.isEmpty, let sample = Self.sample(picture, format, captured) else { return }
        // Without the asynchronous flag this returns once the picture is ready, so none is held back until the next one comes.
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { [show] status, _, image, _, _ in
            if status == noErr, let image, let ready = Self.wrap(image, captured) { show(ready, captured) }
        }
        if status != noErr { fail("frame", status) }
    }

    private func fail(_ what: String, _ status: OSStatus) {
        Logger(subsystem: "Promptaway", category: "screen").error("Decoder \(what, privacy: .public): \(status)")
        closed = true
        broken()
    }

    private func prepare(_ found: [Data]) -> Bool {
        guard found.count >= 2 else { return false }
        var made: CMVideoFormatDescription?
        let parts = found.map { [UInt8]($0) }, sizes = parts.map(\.count)
        let held = parts.map { part in let p = UnsafeMutablePointer<UInt8>.allocate(capacity: part.count); p.initialize(from: part, count: part.count); return p }
        defer { held.forEach { $0.deallocate() } }
        guard CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: held.count, parameterSetPointers: held.map { UnsafePointer($0) }, parameterSetSizes: sizes,
                                                                  nalUnitHeaderLength: 4, formatDescriptionOut: &made) == noErr, let made else { return false }
        sets = found; format = made
        if let session, VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: made) { return true }
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        let pictures = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as [CFString: Any]
        guard VTDecompressionSessionCreate(allocator: nil, formatDescription: made, decoderSpecification: nil, imageBufferAttributes: pictures as CFDictionary, outputCallback: nil, decompressionSessionOut: &session) == noErr,
              let session else { return false }
        VTSessionSetProperty(session, key: kVTDecompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        return true
    }

    private static func timing(_ captured: UInt64) -> CMSampleTimingInfo {
        CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(value: CMTimeValue(captured), timescale: 1000), decodeTimeStamp: .invalid)
    }
    private static func sample(_ data: Data, _ format: CMVideoFormatDescription, _ captured: UInt64) -> CMSampleBuffer? {
        var block: CMBlockBuffer?, sample: CMSampleBuffer?, timing = timing(captured), size = data.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size,
                                                 flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block) == noErr, let block,
              data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) }) == noErr,
              CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr else { return nil }
        return sample
    }
    /// A finished picture, marked to go on screen at once rather than at some time.
    private static func wrap(_ image: CVImageBuffer, _ captured: UInt64) -> CMSampleBuffer? {
        var format: CMVideoFormatDescription?, sample: CMSampleBuffer?, timing = timing(captured)
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &format) == noErr, let format,
              CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: image, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return nil }
        if let marks = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true), CFArrayGetCount(marks) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(marks, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}

/// The Mac's Opus packets back into sound, with the system's own converter: 20 ms each, 48 kHz stereo.
final class OpusDecoder {
    private var converter: AudioConverterRef?
    private var served = true
    private let description = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)
    private let held = UnsafeMutableRawPointer.allocate(byteCount: 8_000, alignment: 16)

    init?() {
        var opus = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        var pcm = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                              mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        guard AudioConverterNew(&opus, &pcm, &converter) == noErr else { return nil }
    }
    deinit { if let converter { AudioConverterDispose(converter) }; held.deallocate(); description.deallocate() }

    func decode(_ data: Data) -> [Int16] {
        guard let converter, !data.isEmpty, data.count <= 8_000 else { return [] }
        data.withUnsafeBytes { held.copyMemory(from: $0.baseAddress!, byteCount: data.count) }
        description.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(data.count))
        served = false
        var out = [Int16](repeating: 0, count: 960 * 2 * 2), frames = UInt32(960 * 2)
        let status = out.withUnsafeMutableBytes { bytes in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
            return AudioConverterFillComplexBuffer(converter, { _, count, list, descriptions, user in
                let me = Unmanaged<OpusDecoder>.fromOpaque(user!).takeUnretainedValue()
                guard !me.served else { count.pointee = 0; return 1 }        // no more for now
                me.served = true
                count.pointee = 1
                list.pointee.mNumberBuffers = 1
                list.pointee.mBuffers = AudioBuffer(mNumberChannels: 2, mDataByteSize: me.description.pointee.mDataByteSize, mData: me.held)
                descriptions?.pointee = me.description
                return noErr
            }, Unmanaged.passUnretained(self).toOpaque(), &frames, &list, nil)
        }
        guard status == noErr || status == 1 else { return [] }
        return Array(out.prefix(Int(frames) * 2))
    }
}

/// Plays the Mac's sound: decoded on its own queue, held briefly in a `SoundBuffer`, and fetched by the speaker when it needs more.
/// No piece is dropped on the way in.
final class SoundPlayer: @unchecked Sendable {
    fileprivate struct Playing { var buffer = SoundBuffer(), piece: [Int16] = [], at = 0 }
    private let state = OSAllocatedUnfairLock(initialState: Playing())
    private let queue = DispatchQueue(label: "promptaway.sound", qos: .userInteractive)
    private let opus = OpusDecoder()
    #if DEBUG
    private var count = 0
    #endif
    private var engine: AVAudioEngine?, watchers: [NSObjectProtocol] = [], closed = false

    /// Setting up the speaker can take a second or two, so it never happens on the picture's queue.
    init() { queue.async { [self] in prepare() } }

    private func prepare() {
        guard !closed else { return }
        let engine = AVAudioEngine()
        self.engine = engine
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!, state = state
        let source = AVAudioSourceNode(format: format) { silent, _, count, list -> OSStatus in
            let out = UnsafeMutableAudioBufferListPointer(list), now = Int(DispatchTime.now().uptimeNanoseconds / 1_000_000)
            guard out.count == 2, let left = out[0].mData?.assumingMemoryBound(to: Float.self), let right = out[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let filled = state.withLockUnchecked { s in s.fill(left, right, Int(count), now) }
            for i in filled..<Int(count) { left[i] = 0; right[i] = 0 }
            silent.pointee = ObjCBool(filled == 0)
            return noErr
        }
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: format)
        start()
        // Headphones in or out, or a phone call that ended, stop the engine. It carries on by itself.
        watchers.append(NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { [weak self] _ in self?.again() })
        #if os(iOS)
        watchers.append(NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.ended.rawValue { self?.again() }
        })
        #endif
    }
    deinit { watchers.forEach { NotificationCenter.default.removeObserver($0) } }

    private func again() { queue.async { [weak self] in self?.start() } }
    private func start() {
        guard !closed, let engine, !engine.isRunning else { return }
        #if os(iOS)
        // Beside the phone's own music, not in place of it.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setPreferredIOBufferDuration(0.01)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        do { try engine.start() } catch { Logger(subsystem: "Promptaway", category: "screen").error("Sound: \(error.localizedDescription, privacy: .public)") }
    }

    func play(_ packet: Data) {
        queue.async { [self] in
            guard !closed, let pcm = opus?.decode(packet) else { return }
            state.withLock { $0.buffer.put(pcm) }
            #if DEBUG
            count += 1
            if count % 100 == 0 { let (gaps, wait, loud) = state.withLock { ($0.buffer.gaps, $0.buffer.target, pcm.contains { $0 != 0 }) }; print("sound: \(count) pieces, speaker \(engine?.isRunning == true ? "running" : "STOPPED"), \(gaps) gaps, waits \(wait) ms, \(loud ? "tone" : "SILENT")") }
            #endif
        }
    }
    func close() { queue.async { [self] in closed = true; engine?.stop(); engine = nil } }
}

private extension SoundPlayer.Playing {
    /// Returns how many frames it had.
    mutating func fill(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, _ count: Int, _ now: Int) -> Int {
        var filled = 0
        while filled < count {
            if at >= piece.count { guard let next = buffer.take(now: now, ahead: filled / 48) else { break }; piece = next; at = 0 }
            let run = min(count - filled, (piece.count - at) / 2)
            for i in 0..<run { left[filled + i] = Float(piece[at + i * 2]) / 32_768; right[filled + i] = Float(piece[at + i * 2 + 1]) / 32_768 }
            filled += run; at += run * 2
        }
        return filled
    }
}
