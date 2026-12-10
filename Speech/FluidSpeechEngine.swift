import FluidAudio
import Foundation
import TranscriptFormat

struct FluidSpeechEngine {
    static func progress(_ status: String) {
        // Newline-delimited status messages. The result file is separate from SDK diagnostics.
        FileHandle.standardOutput.write(Data(("Recordline: " + status + "\n").utf8))
    }

    static func transcribe(_ tracks: [RecordingTrack]) async throws -> [TranscriptTurn] {
        let version = AsrModelVersion.ultra
        ModelRegistry.revisionOverrides = ["FluidInference/parakeet-ultra-coreml": "95eaa59a39d4394f047a4dc5cce480388a60d1b6"]
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Recordline/Models", isDirectory: true)
        let asrDir = root.appendingPathComponent("parakeet-ultra-coreml", isDirectory: true)
        let words = try await recognize(tracks, directory: asrDir, version: version)
        progress("Preparing speaker models…")
        let models = try await OfflineDiarizerModels.load(from: root, progressHandler: downloadProgress("Speaker"))
        var turns: [TranscriptTurn] = []
        for (track, tokens) in zip(tracks, words) where !tokens.isEmpty {
            progress("Finding speakers: \(track.name)…")
            let diarizer = OfflineDiarizerManager()
            diarizer.initialize(models: models)
            let segments: [TimedSpeakerSegment]
            do { segments = try await diarizer.process(track.url).segments }
            catch OfflineDiarizationError.noSpeechDetected { segments = [] }
            turns += label(tokens, using: segments, track: track)
        }
        return turns.sorted { $0.start == $1.start ? $0.source < $1.source : $0.start < $1.start }
    }

    private static func recognize(_ tracks: [RecordingTrack], directory: URL, version: AsrModelVersion) async throws -> [[WordTiming]] {
        progress("Preparing transcription model…")
        let models = try await AsrModels.downloadAndLoad(to: directory, version: version, progressHandler: downloadProgress("Transcription"))
        let asr = AsrManager(config: ASRConfig(tdtConfig: TdtConfig(blankId: version.blankId), encoderHiddenSize: version.encoderHiddenSize))
        try await asr.loadModels(models)
        var result: [[WordTiming]] = []
        for track in tracks {
            progress("Transcribing \(track.name)…")
            if track.silent { result.append([]) }
            else {
                var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
                let transcript = try await asr.transcribe(track.url, decoderState: &state)
                let words = buildWordTimings(from: transcript.tokenTimings ?? [])
                guard !words.isEmpty || transcript.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SpeechError("The speech model did not return word timestamps.") }
                result.append(words)
            }
        }
        return result
    }

    private static func downloadProgress(_ name: String) -> ProgressHandler {
        { update in
            switch update.phase {
            case .listing: progress("Checking \(name.lowercased()) model files…")
            case .downloading: progress("Downloading \(name.lowercased()) models: \(Int(update.fractionCompleted * 100))%")
            case .compiling: progress("Preparing \(name.lowercased()) models for this Mac…")
            }
        }
    }

    // Assign each word to the speaker with the greatest time overlap. No overlap means unknown.
    private static func label(_ words: [WordTiming], using segments: [TimedSpeakerSegment], track: RecordingTrack) -> [TranscriptTurn] {
        let sorted = segments.sorted { $0.startTimeSeconds < $1.startTimeSeconds }
        var index = 0, ids: [String: Int] = [:], turns: [TranscriptTurn] = []
        var pieces: [String] = [], speaker: Int?, start = 0.0, end = 0.0
        func flush() {
            if !pieces.isEmpty {
                turns.append(TranscriptTurn(start: track.offset + start, end: track.offset + end, source: track.name, speaker: speaker, text: pieces.joined(separator: " ")))
                pieces.removeAll(keepingCapacity: true)
            }
        }
        for word in words {
            while index < sorted.count && Double(sorted[index].endTimeSeconds) <= word.startTime { index += 1 }
            var best = 0.0, id: String?
            for segment in sorted[index...].prefix(while: { Double($0.startTimeSeconds) < word.endTime }) {
                let overlap = min(word.endTime, Double(segment.endTimeSeconds)) - max(word.startTime, Double(segment.startTimeSeconds))
                if overlap > best { best = overlap; id = segment.speakerId }
            }
            let label = id.map { key -> Int in
                if let known = ids[key] { return known }
                let number = ids.count + 1
                ids[key] = number
                return number
            }
            if label != speaker || word.startTime - end > 1.5 { flush() }
            if pieces.isEmpty { start = word.startTime; speaker = label }
            pieces.append(word.word)
            end = word.endTime
        }
        flush()
        return turns
    }
}
