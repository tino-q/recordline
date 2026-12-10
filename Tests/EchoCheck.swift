import AVFoundation

// A known 30 ms speaker echo, followed by independent microphone audio.
// Uses the same PCM adapter, reference queue and WebRTC library as live capture.
enum EchoCheck {
    static func run() throws {
        let echo = try WebRTCEcho()
        let stereo = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let mono = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let ref = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 480)!
        let mic = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 480)!
        mic.frameLength = 480
        ref.frameLength = 480
        var delayed = [Float](repeating: 0, count: 1440)
        var rng: UInt32 = 9031
        var micEnergy = 0.0, remainingEcho = 0.0, nearInput = 0.0, nearOutput = 0.0
        for frame in 0..<850 {
            let stamp = CMTime(value: Int64(frame * 480), timescale: 48000)
            for i in 0..<480 {
                rng = rng &* 1664525 &+ 1013904223
                let position = frame * 480 + i
                let speaker: Float = frame < 650 ? Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.25 : 0
                let near: Float = frame >= 650 ? Float(0.15 * sin(Double(position) * 0.055)) : 0
                ref.floatChannelData![0][i] = 0
                ref.floatChannelData![1][i] = speaker
                mic.floatChannelData![0][i] = near + delayed[position % 1440] * 0.55
                delayed[position % 1440] = speaker
            }
            try echo.render(VoiceMicrophone.packet(ref, stamp: stamp))
            guard let cleaned = try echo.clean(VoiceMicrophone.packet(mic, stamp: stamp)) else { throw RecorderError("Missing AEC3 frame") }
            try TakeCheck.require(cleaned.presentationTimeStamp == stamp && cleaned.numSamples == 480, "AEC3 shifted the microphone timeline")
            let energy = try cleaned.withAudioBufferList { buffers, _ in
                UnsafeBufferPointer(start: buffers[0].mData!.assumingMemoryBound(to: Float.self), count: 480).reduce(0.0) { $0 + Double($1 * $1) }
            }
            let input = UnsafeBufferPointer(start: mic.floatChannelData![0], count: 480).reduce(0.0) { $0 + Double($1 * $1) }
            switch frame {
            case 450..<650: micEnergy += input; remainingEcho += energy
            case 750..<850: nearInput += input; nearOutput += energy
            default: break
            }
        }
        let reduction = 10 * log10(micEnergy / max(remainingEcho, 1e-20))
        try TakeCheck.require(reduction > 10 && nearOutput > nearInput * 0.1, "AEC3 failed echo or near-end check: \(reduction) dB, near power \(nearOutput / nearInput)")
        print(String(format: "PASS: AEC3 reduced synthetic speaker echo by %.1f dB and retained independent mic audio", reduction))
        try checkPartialFrame()
    }

    private static func checkPartialFrame() throws {
        let echo = try WebRTCEcho()
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let mic = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 304)!
        mic.frameLength = 304
        mic.floatChannelData![0].initialize(repeating: 0.01, count: 304)
        mic.frameLength = 137
        let first = try echo.clean(VoiceMicrophone.packet(mic, stamp: .zero))
        try TakeCheck.require(first == nil, "A partial AEC3 frame was emitted early")
        mic.frameLength = 304
        let output = try echo.clean(VoiceMicrophone.packet(mic, stamp: CMTime(value: 137, timescale: 44100)))
        try TakeCheck.require(output?.numSamples == 441 && output?.presentationTimeStamp == .zero, "AEC3 lost the start of a fragmented 44.1 kHz mic frame")
        print("PASS: 44.1 kHz microphone, partial callbacks, silent playback")
    }
}
