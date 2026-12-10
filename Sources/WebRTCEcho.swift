import AVFoundation

enum EchoMode: Int, CaseIterable {
    case apple, webRTC
    var title: String { self == .apple ? "Apple" : "WebRTC AEC3" }
}

// Lives on the capture queue. Neither the microphone nor the reference is played back.
final class WebRTCEcho {
    private let processor: OpaquePointer
    private var output: AVAudioPCMBuffer?

    init() throws {
        guard let processor = rl_aec_create() else { throw RecorderError("Cannot start WebRTC AEC3.") }
        self.processor = processor
    }
    deinit { rl_aec_destroy(processor) }

    private func format(_ sample: CMSampleBuffer) throws -> AVAudioFormat {
        guard let description = sample.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description),
              let format = AVAudioFormat(streamDescription: asbd), format.commonFormat == .pcmFormatFloat32,
              sample.presentationTimeStamp.isNumeric else { throw RecorderError("AEC3 requires timestamped float audio.") }
        return format
    }
    private func tick(_ sample: CMSampleBuffer) -> Int64 {
        CMTimeConvertScale(sample.presentationTimeStamp, timescale: 48000, method: .roundHalfAwayFromZero).value
    }

    func render(_ sample: CMSampleBuffer) throws {
        let format = try format(sample)
        guard format.sampleRate == 48000, format.channelCount == 2 else { throw RecorderError("AEC3 requires stereo system audio at 48 kHz.") }
        try sample.withAudioBufferList { buffers, _ in
            let stride: Int32 = format.isInterleaved ? 2 : 1
            guard let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = format.isInterleaved ? left.advanced(by: 1) : buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
                throw RecorderError("Missing system audio samples.")
            }
            rl_aec_render(processor, tick(sample), Int32(sample.numSamples), left, right, stride)
        }
    }

    func clean(_ sample: CMSampleBuffer) throws -> CMSampleBuffer? {
        let format = try format(sample)
        guard format.channelCount == 1 else { throw RecorderError("AEC3 requires a mono microphone.") }
        let rate = Int32(format.sampleRate)
        let capacity = AVAudioFrameCount(sample.numSamples + Int(rate / 100))
        if output?.format != format || (output?.frameCapacity ?? 0) < capacity {
            output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity)
        }
        guard let output, let destination = output.floatChannelData?[0] else { throw RecorderError("Cannot allocate the AEC3 output buffer.") }
        var first: Int64 = 0
        let written = try sample.withAudioBufferList { buffers, _ -> Int32 in
            guard let data = buffers[0].mData else { throw RecorderError("Missing microphone samples.") }
            return rl_aec_capture(processor, tick(sample), rate, Int32(sample.numSamples), data.assumingMemoryBound(to: Float.self), destination, &first)
        }
        guard written >= 0 else { throw RecorderError("WebRTC AEC3 failed at \(rate) Hz (code \(written)).") }
        guard written > 0 else { return nil } // Partial 10 ms block retained for the next packet.
        output.frameLength = AVAudioFrameCount(written)
        return try VoiceMicrophone.packet(output, stamp: CMTime(value: first, timescale: 48000))
    }
}
