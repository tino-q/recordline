import AVFoundation
import CoreMedia

struct RecorderError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Source: String, CaseIterable { case microphone = "Microphone", system = "System Audio" }

// Each span maps a capture-clock interval to its start on the saved timeline.
private struct Span {
    let start: CMTime
    let offset: CMTime
    var end: CMTime?
}

private final class Track {
    let file: AVAudioFile
    let format: AVAudioFormat
    private let silence: AVAudioPCMBuffer
    // AVAudioFile.framePosition can lag behind frames accepted into its converter.
    private var written: Int64 = 0
    private var scratch: AVAudioPCMBuffer?

    init(url: URL, format: AVAudioFormat) throws {
        self.format = format
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false]
        file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: format.commonFormat,
                               interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw RecorderError("Cannot allocate the audio buffer.")
        }
        silence = buffer
        silence.frameLength = silence.frameCapacity
        for part in UnsafeMutableAudioBufferListPointer(silence.mutableAudioBufferList) {
            if let data = part.mData { memset(data, 0, Int(part.mDataByteSize)) }
        }
    }

    func frame(_ time: CMTime) -> Int64 { Int64((time.seconds * format.sampleRate).rounded()) }

    func pad(to frame: Int64) throws {
        while written < frame {
            silence.frameLength = AVAudioFrameCount(min(Int64(silence.frameCapacity), frame - written))
            try file.write(from: silence)
            written += Int64(silence.frameLength)
        }
    }

    func append(_ sample: CMSampleBuffer, from first: Int64, until last: Int64, at target: Int64) throws {
        let overlap = max(0, written - target)
        let count = last - first - overlap
        guard count > 0 else { return }
        try pad(to: target)
        if Int64(scratch?.frameCapacity ?? 0) < count {
            scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count))
        }
        guard let buffer = scratch else {
            throw RecorderError("Cannot allocate the audio buffer.")
        }
        buffer.frameLength = AVAudioFrameCount(count)
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: Int32(first + overlap),
            frameCount: Int32(count), into: buffer.mutableAudioBufferList)
        guard status == noErr else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
        try file.write(from: buffer)
        written += count
    }
}

// Called on the serial capture queue. CAF scratch files can exceed the WAV size limit.
final class Take {
    let directory: URL
    private var spans: [Span] = []
    private var tracks: [Source: Track] = [:]
    private func url(_ source: Source) -> URL { directory.appendingPathComponent(source.rawValue + ".caf") }
    var movie: URL { directory.appendingPathComponent("Recording.mov") }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Recordline-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    func elapsed(at time: CMTime) -> CMTime {
        guard let span = spans.last else { return .zero }
        return span.offset + ((span.end ?? time) - span.start)
    }

    func resume(at time: CMTime) { spans.append(Span(start: time, offset: elapsed(at: time))) }
    func pause(at time: CMTime) {
        if !spans.isEmpty && spans[spans.count - 1].end == nil { spans[spans.count - 1].end = time }
    }

    func append(_ sample: CMSampleBuffer, source: Source) throws {
        guard !spans.isEmpty, sample.numSamples > 0, let desc = sample.formatDescription,
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(desc),
              let format = AVAudioFormat(streamDescription: asbd), format.sampleRate > 0 else { return }
        let track: Track
        if let existing = tracks[source] {
            guard existing.format == format else { throw RecorderError("The \(source.rawValue) format changed. Start a new recording.") }
            track = existing
        } else {
            track = try Track(url: url(source), format: format)
            tracks[source] = track
        }
        let stamp = sample.presentationTimeStamp
        guard stamp.isNumeric else { throw RecorderError("An audio packet has no timestamp.") }
        let count = Int64(sample.numSamples)
        // Usually only the last span intersects. Late packets use their own timestamps.
        var index = spans.count - 1
        while index > 0, let end = spans[index - 1].end, end > stamp { index -= 1 }
        for span in spans[index...] {
            let first = max(0, track.frame(span.start - stamp))
            let last = min(count, span.end.map { track.frame($0 - stamp) } ?? count)
            if last > first {
                try track.append(sample, from: first, until: last, at: track.frame(span.offset + (stamp - span.start)) + first)
            }
        }
    }

    func closeTracks(at time: CMTime) throws {
        pause(at: time)
        let duration = elapsed(at: time)
        guard duration > .zero, tracks[.microphone] != nil else { throw RecorderError("No microphone audio was received. Check the input device and microphone permission.") }
        if tracks[.system] == nil {
            let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
            tracks[.system] = try Track(url: url(.system), format: format)
        }
        for track in tracks.values { try track.pad(to: track.frame(duration)) }
        tracks.removeAll() // Close files and flush their headers before export.
    }

    func export() async throws {
        let composition = AVMutableComposition()
        for source in Source.allCases {
            let asset = AVURLAsset(url: url(source))
            guard let input = try await asset.loadTracks(withMediaType: .audio).first,
                  let output = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                throw RecorderError("Cannot create the \(source.rawValue) track.")
            }
            try output.insertTimeRange(try await input.load(.timeRange), of: input, at: .zero)
        }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
            throw RecorderError("Cannot create the QuickTime file.")
        }
        try await export.export(to: movie, as: .mov)
    }

    func save(to destination: URL) throws {
        let manager = FileManager.default
        // Stage beside the destination so replacement is atomic, even across volumes.
        let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? manager.removeItem(at: folder) }
        let staged = folder.appendingPathComponent("Recording.mov")
        try manager.copyItem(at: movie, to: staged)
        if manager.fileExists(atPath: destination.path) {
            _ = try manager.replaceItemAt(destination, withItemAt: staged)
        } else { try manager.moveItem(at: staged, to: destination) }
    }

    func discard() throws { try FileManager.default.removeItem(at: directory) }
}
