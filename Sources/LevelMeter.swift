import AppKit

@MainActor
final class LevelMeter: NSView {
    private let color: NSColor
    private var level: Float = 0
    private var peak: Float = 0
    private var holdUntil: TimeInterval = 0
    private var lastUpdate = ProcessInfo.processInfo.systemUptime
    private let segments = 28

    init(source: Source, color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        setAccessibilityLabel(source.rawValue)
        setAccessibilityValue("Silent")
    }
    required init?(coder: NSCoder) { nil }
    override var intrinsicContentSize: NSSize { NSSize(width: 224, height: 12) }

    func update(_ amplitude: Float) {
        let now = ProcessInfo.processInfo.systemUptime
        let decay = Float(now - lastUpdate)
        lastUpdate = now
        let db = 20 * log10(max(amplitude, 0.001))
        let next = min(1, max(0, (db + 60) / 60))
        level = max(next, level - decay * 1.5)
        if next >= peak { peak = next; holdUntil = now + 0.65 }
        else if now > holdUntil { peak = max(level, peak - decay) }
        setAccessibilityValue(level > 0 ? "\(Int((level * 60 - 60).rounded())) dBFS" : "Silent")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let step = bounds.width / CGFloat(segments)
        let count = Int(ceil(level * Float(segments)))
        let marker = Int(ceil(peak * Float(segments))) - 1
        for index in 0..<segments {
            let active = index < count || index == marker
            let tint = index == segments - 1 ? NSColor.systemRed : index >= segments - 4 ? .systemOrange : color
            (active ? tint : NSColor.tertiaryLabelColor.withAlphaComponent(0.18)).setFill()
            let rect = NSRect(x: CGFloat(index) * step, y: 0, width: step - 2, height: bounds.height)
            NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
        }
    }
}
