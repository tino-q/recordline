import Foundation

public struct TranscriptTurn: Codable, Sendable {
    public let start: Double
    public let end: Double
    public let source: String
    public let speaker: Int?
    public let text: String

    public init(start: Double, end: Double, source: String, speaker: Int?, text: String) {
        self.start = start
        self.end = end
        self.source = source
        self.speaker = speaker
        self.text = text
    }

    public var line: String {
        let seconds = max(0, Int(start))
        let label = speaker.map(String.init) ?? "?"
        return String(format: "[%02d:%02d:%02d]", seconds / 3600, seconds / 60 % 60, seconds % 60) + " \(source) \(label): \(text)"
    }
}
