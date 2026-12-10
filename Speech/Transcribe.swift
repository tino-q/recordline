import AVFoundation
import TranscriptFormat

@main
struct Transcribe {
    static func main() async {
        let args = CommandLine.arguments
        guard args.count == 3 else { exit(2) }
        let directory = URL(fileURLWithPath: args[2], isDirectory: true)
        do {
            let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))
            let audio = try await asset.loadTracks(withMediaType: .audio)
            guard audio.count == 2 else { throw SpeechError("Choose a Recordline movie with two audio tracks.") }
            FluidSpeechEngine.progress("Reading microphone and system audio…")
            var tracks: [RecordingTrack] = []
            for (track, name) in zip(audio, ["Mic", "Call"]) {
                tracks.append(try await RecordingTrack.extract(asset, track: track, name: name, directory: directory))
            }
            let turns = try await FluidSpeechEngine.transcribe(tracks)
            try JSONEncoder().encode(turns).write(to: directory.appendingPathComponent("transcript.json"), options: .atomic)
        } catch {
            let message = error.localizedDescription
            try? Data(message.utf8).write(to: directory.appendingPathComponent("error.txt"))
            FileHandle.standardError.write(Data((message + "\n").utf8))
            exit(1)
        }
    }
}
