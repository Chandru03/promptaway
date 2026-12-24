import AudioToolbox
import CoreMedia
import Foundation

/// The Mac's sound as Opus, 20 ms a packet, for phones watching its screen. macOS's own encoder, so nothing is added to the app.
final class OpusEncoder: @unchecked Sendable {
    static let rate = 48_000.0, frames = 960, channels = 2

    private var converter: AudioConverterRef?
    private var pcm: [Float] = []                       // interleaved stereo, waiting to be encoded
    private let chunk = UnsafeMutablePointer<Float>.allocate(capacity: OpusEncoder.frames * OpusEncoder.channels)
    private let out = UnsafeMutableRawPointer.allocate(byteCount: 4_000, alignment: 16)
    fileprivate var served = false

    init?(bitRate: UInt32 = 128_000) {
        var input = AudioStreamBasicDescription(mSampleRate: Self.rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var output = AudioStreamBasicDescription(mSampleRate: Self.rate, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0,
                                                 mFramesPerPacket: UInt32(Self.frames), mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        guard AudioConverterNew(&input, &output, &converter) == noErr, let converter else { return nil }
        var rate = bitRate
        AudioConverterSetProperty(converter, kAudioConverterEncodeBitRate, UInt32(MemoryLayout<UInt32>.size), &rate)
    }

    deinit {
        if let converter { AudioConverterDispose(converter) }
        chunk.deallocate(); out.deallocate()
    }

    /// Takes what ScreenCaptureKit captured: float samples, one buffer per channel or interleaved.
    func add(_ sample: CMSampleBuffer, emit: (Data) -> Void) {
        guard let format = CMSampleBufferGetFormatDescription(sample), let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee,
              asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0, asbd.mBitsPerChannel == 32 else { return }
        var needed = 0
        CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
                                                                blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        let list = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
        defer { list.deallocate() }
        let buffers = list.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample, bufferListSizeNeededOut: nil, bufferListOut: buffers, bufferListSize: needed,
                                                                      blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: &block) == noErr else { return }
        let all = UnsafeMutableAudioBufferListPointer(buffers)
        let count = CMSampleBufferGetNumSamples(sample)
        if all.count >= 2, let left = all[0].mData?.assumingMemoryBound(to: Float.self), let right = all[1].mData?.assumingMemoryBound(to: Float.self) {
            pcm.reserveCapacity(pcm.count + count * 2)
            for i in 0..<count { pcm.append(left[i]); pcm.append(right[i]) }
        } else if let only = all.first?.mData?.assumingMemoryBound(to: Float.self) {
            if asbd.mChannelsPerFrame >= 2 { pcm.append(contentsOf: UnsafeBufferPointer(start: only, count: count * 2)) }
            else { for i in 0..<count { pcm.append(only[i]); pcm.append(only[i]) } }
        }
        drain(emit)
    }

    /// For tests: a quiet tone instead of the Mac's real sound.
    func addTone(_ count: Int, phase: inout Double, emit: (Data) -> Void) {
        for _ in 0..<count {
            let value = Float(sin(phase) * 0.1)
            pcm.append(value); pcm.append(value)
            phase += 2 * .pi * 440 / Self.rate
        }
        drain(emit)
    }

    private func drain(_ emit: (Data) -> Void) {
        // Never let a backlog build: more than a quarter of a second waiting means something stalled, so start fresh.
        if pcm.count > Self.frames * Self.channels * 12 { pcm.removeFirst(pcm.count - Self.frames * Self.channels * 2) }
        while pcm.count >= Self.frames * Self.channels, let converter {
            pcm.withUnsafeBufferPointer { chunk.update(from: $0.baseAddress!, count: Self.frames * Self.channels) }
            pcm.removeFirst(Self.frames * Self.channels)
            served = false
            var packets: UInt32 = 1
            var description = AudioStreamPacketDescription()
            var output = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 4_000, mData: out))
            let status = AudioConverterFillComplexBuffer(converter, { _, packets, data, _, user in
                let me = Unmanaged<OpusEncoder>.fromOpaque(user!).takeUnretainedValue()
                guard !me.served else { packets.pointee = 0; return 1 }       // asks for more than we have: wait for the next 20 ms
                me.served = true
                packets.pointee = UInt32(OpusEncoder.frames)
                data.pointee.mNumberBuffers = 1
                data.pointee.mBuffers = AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(OpusEncoder.frames * 8), mData: UnsafeMutableRawPointer(me.chunk))
                return noErr
            }, Unmanaged.passUnretained(self).toOpaque(), &packets, &output, &description)
            if (status == noErr || status == 1), packets > 0, output.mBuffers.mDataByteSize > 0 {
                emit(Data(bytes: out, count: Int(output.mBuffers.mDataByteSize)))
            }
        }
    }
}
