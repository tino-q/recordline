import AVFoundation

final class VoiceMicrophone {
    private let engine = AVAudioEngine()
    private var observer: NSObjectProtocol?
    private var tapped = false

    func start(clock: CMClock, mode: EchoMode, receive: @escaping (Result<CMSampleBuffer, Error>) -> Void) throws {
        let input = engine.inputNode
        if mode == .apple {
            try input.setVoiceProcessingEnabled(true)
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let rate = input.outputFormat(forBus: 0).sampleRate
        guard rate > 0, let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1) else {
            throw RecorderError("The microphone has no active audio format.")
        }
        input.installTap(onBus: 0, bufferSize: 4800, format: mono) { buffer, time in
            guard buffer.frameLength > 0 else { return }
            receive(Result { try Self.packet(buffer, at: time, clock: clock) })
        }
        tapped = true
        do { try engine.start() } catch { stop(); throw error }
        observer = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil) { _ in
            receive(.failure(RecorderError("The audio device configuration changed. Start a new recording.")))
        }
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        engine.stop()
        if tapped { engine.inputNode.removeTap(onBus: 0); tapped = false }
    }

    static func packet(_ buffer: AVAudioPCMBuffer, at time: AVAudioTime, clock: CMClock) throws -> CMSampleBuffer {
        guard time.isHostTimeValid else { throw RecorderError("The microphone supplied no capture timestamp.") }
        let stamp = CMSyncConvertTime(CMClockMakeHostTimeFromSystemUnits(time.hostTime), from: CMClockGetHostTimeClock(), to: clock)
        guard stamp.isNumeric else { throw RecorderError("Cannot align the microphone and system audio clocks.") }
        return try packet(buffer, stamp: stamp)
    }

    static func packet(_ buffer: AVAudioPCMBuffer, stamp: CMTime) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(buffer.format.sampleRate)), presentationTimeStamp: stamp, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        func check(_ status: OSStatus) throws {
            if status != noErr { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        }
        try check(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: buffer.format.formatDescription, sampleCount: Int(buffer.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample))
        guard let sample else { throw RecorderError("Cannot create the microphone packet.") }
        // The tap owns its buffer. Copy the PCM before the callback returns.
        try check(CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList))
        try check(CMSampleBufferSetDataReady(sample))
        return sample
    }
}
