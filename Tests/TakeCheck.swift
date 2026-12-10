import AVFoundation

@main
struct TakeCheck {
    static func require(_ condition: Bool, _ message: String) throws {
        guard condition else { throw RecorderError(message) }
    }
    static func ok(_ status: OSStatus) throws {
        try require(status == noErr, "Core Media status: \(status)")
    }
    static func t(_ frame: Int) -> CMTime { CMTime(value: Int64(frame), timescale: 48000) }

    static func pcm(values: [Int16], channels: UInt32) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: channels)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(values.count))!
        buffer.frameLength = buffer.frameCapacity
        for channel in 0..<Int(channels) {
            for (index, value) in values.enumerated() { buffer.floatChannelData![channel][index] = Float(value) / 32768 }
        }
        return buffer
    }

    static func packet(at start: Int, values: [Int16], channels: UInt32) throws -> CMSampleBuffer {
        let buffer = pcm(values: values, channels: channels)
        var timing = CMSampleTimingInfo(duration: t(1), presentationTimeStamp: t(start), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        try ok(CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: buffer.format.formatDescription, sampleCount: values.count, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sample))
        try ok(CMSampleBufferSetDataBufferFromAudioBufferList(sample!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: buffer.audioBufferList))
        try ok(CMSampleBufferSetDataReady(sample!))
        return sample!
    }

    static func inspect(_ url: URL, expected: [[Int16]]) async throws {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.load(.tracks)
        try require(tracks.count == 2 && tracks.allSatisfy { $0.mediaType == .audio }, "Expected two audio tracks only")
        for (index, track) in tracks.enumerated() {
            let range = try await track.load(.timeRange)
            try require(range.start == .zero && abs(range.duration.seconds - t(expected[index].count).seconds) < 0.5 / 48000, "Wrong track timestamps: \(range)")
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false])
            reader.add(output)
            try require(reader.startReading(), "Reader did not start")
            var audio = [Int16]()
            while let sample = output.copyNextSampleBuffer(), let block = sample.dataBuffer {
                let channels = Int(CMAudioFormatDescriptionGetStreamBasicDescription(sample.formatDescription!)!.pointee.mChannelsPerFrame)
                try require(channels == index + 1, "Wrong channel count")
                var words = [Int16](repeating: 0, count: block.dataLength / 2)
                try ok(words.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) })
                audio.append(contentsOf: stride(from: 0, to: words.count, by: channels).map { words[$0] })
            }
            try require(reader.status == .completed && audio == expected[index], "Track \(index + 1) has incorrect PCM samples or alignment (\(audio.count) frames)")
        }
    }

    static func run() async throws {
        try EchoCheck.run()
        var levels = Levels()
        let stereo = pcm(values: [0, 0], channels: 2)
        stereo.floatChannelData![1][0] = -0.75
        let playback = try VoiceMicrophone.packet(stereo, at: AVAudioTime(hostTime: 0), clock: CMClockGetHostTimeClock())
        try levels.observe(playback, source: .system)
        try levels.observe(packet(at: 2, values: [0], channels: 2), source: .system)
        try levels.observe(packet(at: 0, values: [8192], channels: 1), source: .microphone)
        try require(levels.microphone == 0.25 && levels.system == 0.75, "Meters must keep independent peaks including right-channel transients")
        print("PASS: microphone and system levels, stereo peak detection, short transients")
        let take = try Take()
        defer { try? take.discard() }
        let mic = [Int16](repeating: 1200, count: 4800)
        let system = [Int16](repeating: -2300, count: 4800)
        let excluded = [Int16](repeating: 9999, count: 4800)
        take.resume(at: t(48000))
        take.pause(at: t(52800))
        take.resume(at: t(57600))
        // Late packets cross both pause boundaries. System audio starts 480 frames later.
        try take.append(packet(at: 48480, values: Array(system.dropFirst(480)) + excluded + system, channels: 2), source: .system)
        let buffer = pcm(values: mic + excluded + mic, channels: 1)
        let when = AVAudioTime(hostTime: CMClockConvertHostTimeToSystemUnits(t(48000)))
        let processed = try VoiceMicrophone.packet(buffer, at: when, clock: CMClockGetHostTimeClock())
        buffer.floatChannelData![0][0] = 0 // The tap can reuse its storage after delivery.
        try take.append(processed, source: .microphone)
        take.pause(at: t(62400))
        try take.closeTracks(at: t(96000))
        try await take.export()
        let destination = take.directory.appendingPathComponent("Chosen name.mov")
        let invalid = take.directory.appendingPathComponent("missing/subfolder/Recording.mov")
        do { try take.save(to: invalid); throw RecorderError("Invalid save unexpectedly succeeded") } catch let error as NSError where error.domain == NSCocoaErrorDomain { }
        try take.save(to: destination)
        try take.save(to: destination) // Replace a previous save.
        try await inspect(destination, expected: [mic + mic, Array(repeating: 0, count: 480) + system.dropFirst(480) + system])
        print("PASS: two independent tracks, timestamp alignment, pause/resume, stop while paused, save retry, Save As and replacement")

        let quiet = try Take()
        quiet.resume(at: t(0))
        try quiet.append(packet(at: 0, values: mic, channels: 1), source: .microphone)
        try quiet.closeTracks(at: t(4800))
        try await quiet.export()
        try await inspect(quiet.movie, expected: [mic, Array(repeating: 0, count: mic.count)])
        try quiet.discard()
        try require(!FileManager.default.fileExists(atPath: quiet.directory.path), "Discard left the take on disk")
        print("PASS: silent system output, stop while recording, discard")
    }

    static func main() async {
        do { try await run() } catch { print("FAIL: \(error.localizedDescription)"); exit(1) }
    }
}
