import AVFoundation

struct SpeechError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct RecordingTrack {
    let name: String
    let url: URL
    let offset: Double
    let silent: Bool

    // Downmix one track at a time, never mix the mic and call audio together.
    static func extract(_ asset: AVAsset, track: AVAssetTrack, name: String, directory: URL) async throws -> Self {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: [track], audioSettings: format.settings)
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? SpeechError("Cannot read the \(name) track.") }
        let url = directory.appendingPathComponent(name + ".caf")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        var scratch: AVAudioPCMBuffer?
        var first: Double?
        var silent = true
        while let sample = output.copyNextSampleBuffer() {
            let count = AVAudioFrameCount(sample.numSamples)
            if count > 0 {
                if first == nil { first = sample.presentationTimeStamp.seconds }
                if (scratch?.frameCapacity ?? 0) < count { scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count) }
                guard let scratch else { throw SpeechError("Cannot allocate the transcription audio buffer.") }
                scratch.frameLength = count
                let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(count), into: scratch.mutableAudioBufferList)
                guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
                if silent { silent = !UnsafeBufferPointer(start: scratch.floatChannelData![0], count: Int(count)).contains { $0 != 0 } }
                try file.write(from: scratch)
            }
        }
        guard reader.status == .completed else { throw reader.error ?? SpeechError("Incomplete \(name) audio.") }
        return Self(name: name, url: url, offset: first ?? 0, silent: silent)
    }
}
