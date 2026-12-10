import AppKit
import UniformTypeIdentifiers

@main
@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    enum State { case ready, starting, recording, paused, finishing, stopped, saving }
    private var state = State.ready { didSet { render() } }
    private var capture: Capture?
    private var take: Take?
    private var transcript: TranscriptSheet?
    private let micMeter = LevelMeter(source: .microphone, color: .systemTeal)
    private let speakerMeter = LevelMeter(source: .system, color: .systemBlue)
    private lazy var echoSelector = NSSegmentedControl(labels: EchoMode.allCases.map(\.title), trackingMode: .selectOne, target: self, action: #selector(switchEchoMode))
    private var timer: Timer?
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    private let status = NSTextField(labelWithString: "")
    private let time = NSTextField(labelWithString: "00:00:00")
    private let buttons = NSStackView()

    static func main() {
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.applicationIconImage = Bundle.main.image(forResource: "Recordline")
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Recordline", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let item = NSMenuItem()
        item.submenu = appMenu
        menu.addItem(item)
        NSApp.mainMenu = menu
        window.title = "Recordline"
        window.isReleasedWhenClosed = false
        window.delegate = self
        time.font = .monospacedDigitSystemFont(ofSize: 42, weight: .medium)
        status.textColor = .secondaryLabelColor
        let meters = NSGridView(views: [
            [NSTextField(labelWithString: "Microphone"), micMeter],
            [NSTextField(labelWithString: "System Audio"), speakerMeter]
        ])
        meters.columnSpacing = 12
        meters.rowSpacing = 8
        meters.yPlacement = .center
        echoSelector.selectedSegment = EchoMode.apple.rawValue
        echoSelector.setAccessibilityLabel("Echo cancellation")
        let modes = NSStackView(views: [NSTextField(labelWithString: "Echo cancellation"), echoSelector])
        let stack = NSStackView(views: [status, time, meters, modes, buttons])
        stack.orientation = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = window.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo: content.centerXAnchor), stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)])
        render()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        monitor()
    }

    private func button(_ title: String, _ action: Selector, primary: Bool = false) {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .rounded
        if primary { button.keyEquivalent = "\r" }
        buttons.addArrangedSubview(button)
    }

    private func transcriptionButton(_ title: String, _ action: Selector) {
        button(title, action)
        let label = "About transcription models"
        let info = NSButton(image: NSImage(systemSymbolName: "info.circle", accessibilityDescription: label)!, target: self, action: #selector(showModelInfo))
        info.isBordered = false
        info.toolTip = label
        info.setAccessibilityLabel(label)
        buttons.addArrangedSubview(info)
    }

    @objc private func showModelInfo() {
        let path = "~/Library/Application Support/Recordline/Models"
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let alert = NSAlert()
        alert.messageText = "Transcription models"
        alert.informativeText = "Recordline downloads the models the first time you transcribe. Recording alone does not need them.\n\nModel folder:\n\(path)\n\nTo free the space, move the Models folder to the Trash in Finder and empty the Trash. This keeps your recordings. The models download again the next time you transcribe."
        alert.addButton(withTitle: "Done")
        if FileManager.default.fileExists(atPath: url.path) {
            alert.addButton(withTitle: "Show in Finder")
        }
        alert.beginSheetModal(for: window) { response in
            if response == .alertSecondButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }
        }
    }

    private func render() {
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        echoSelector.isEnabled = state == .ready
        switch state {
        case .ready:
            status.stringValue = capture == nil ? "Monitoring unavailable" : "Monitoring · Not recording"
            time.stringValue = "00:00:00"
            if capture == nil { button("Retry Monitoring", #selector(monitor), primary: true) }
            else { button("Start Recording", #selector(start), primary: true) }
            transcriptionButton("Transcribe File…", #selector(transcribeFile))
        case .starting:
            status.stringValue = "Waiting for capture access…"
            transcriptionButton("Transcribe File…", #selector(transcribeFile))
        case .recording, .paused:
            status.stringValue = state == .paused ? "Paused" : "Recording"
            button(state == .paused ? "Resume" : "Pause", #selector(togglePause), primary: true)
            button("Stop", #selector(stop))
        case .finishing: status.stringValue = "Finishing recording…"
        case .stopped:
            status.stringValue = "Unsaved recording"
            button("Discard…", #selector(discard))
            transcriptionButton("Transcribe", #selector(transcribeTake))
            button("Save As…", #selector(saveAs), primary: true)
        case .saving: status.stringValue = "Saving…"
        }
    }

    private func show(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    @objc private func switchEchoMode() {
        guard state == .ready else { return }
        monitor()
    }

    @objc private func monitor() {
        guard state == .ready else { return }
        state = .starting
        let previous = capture
        let mode = EchoMode(rawValue: echoSelector.selectedSegment)!
        let session = Capture()
        capture = session
        Task { [self, session] in
            do {
                await previous?.stopMonitoring()
                session.interrupted = { [weak self, weak session] error in
                    Task { @MainActor in
                        guard let self, let session, self.capture === session, self.state != .starting else { return }
                        self.interruption(error)
                    }
                }
                try await session.start(mode: mode)
                state = .ready
            } catch {
                capture = nil
                state = .ready
                show("Cannot monitor with \(mode.title)", error.localizedDescription)
            }
        }
    }

    @objc private func start() {
        guard state == .ready, let capture else { return }
        do {
            let take = try Take()
            self.take = take
            capture.record(into: take)
            state = .recording
        } catch { show("Cannot start recording", error.localizedDescription) }
    }

    private func refresh() {
        let levels = capture?.readLevels() ?? Levels()
        micMeter.update(levels.microphone)
        speakerMeter.update(levels.system)
        if state == .recording { updateTime() }
    }

    private func updateTime() {
        guard let capture else { return }
        let seconds = max(0, Int(capture.elapsed))
        time.stringValue = String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    @objc private func togglePause() {
        if state == .recording { capture?.pause(); state = .paused }
        else if state == .paused { capture?.resume(); state = .recording }
        updateTime()
    }

    @objc private func stop() { finish(reason: nil) }
    private func interruption(_ error: Error) {
        guard let session = capture else { return }
        if state == .recording || state == .paused { finish(reason: error) }
        capture = nil
        Task { await session.stopMonitoring() }
        render()
        if state != .finishing { show("Monitoring stopped", error.localizedDescription) }
    }

    private func finish(reason: Error?) {
        guard let capture, let take, state == .recording || state == .paused else { return }
        updateTime()
        state = .finishing
        Task {
            do {
                try await capture.finish(take)
                state = .stopped
                if let reason { show("Recording interrupted", reason.localizedDescription + "\nYou can save the captured audio.") }
            } catch {
                self.take = nil
                state = .ready
                show("Cannot finish recording", error.localizedDescription + "\nTemporary audio: " + take.directory.path)
            }
        }
    }

    @objc private func transcribeFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.prompt = "Transcribe"
        panel.beginSheetModal(for: window) { response in
            if response == .OK, let url = panel.url { self.transcribe(url) }
        }
    }

    @objc private func transcribeTake() {
        if state == .stopped, let take { transcribe(take.movie) }
    }

    private func transcribe(_ url: URL) {
        let sheet = TranscriptSheet()
        transcript = sheet
        sheet.present(file: url, on: window) { self.transcript = nil }
    }

    @objc private func saveAs() {
        guard state == .stopped, let take else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.quickTimeMovie]
        panel.nameFieldStringValue = "Recording.mov"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            self.state = .saving
            Task {
                do {
                    try await Task.detached { try take.save(to: url) }.value
                    self.clearTake()
                } catch { self.state = .stopped; self.show("Cannot save recording", error.localizedDescription) }
            }
        }
    }

    private func clearTake() {
        do { try take?.discard(); take = nil; state = .ready }
        catch { show("Cannot remove temporary recording", error.localizedDescription); state = .stopped }
    }

    @objc private func discard() {
        guard state == .stopped, confirmDiscard() else { return }
        clearTake()
    }

    private func confirmDiscard() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Discard this recording?"
        alert.informativeText = "This deletes the unsaved audio."
        alert.addButton(withTitle: "Keep Recording")
        alert.addButton(withTitle: "Discard")
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func mayClose() -> Bool {
        if let transcript { transcript.closeOrCancel(); return false }
        if state == .ready || state == .starting { return true }
        if state == .stopped {
            guard confirmDiscard() else { return false }
            clearTake()
            return state == .ready
        }
        if state == .recording || state == .paused { show("Recording is open", "Stop the recording before closing the window.") }
        return false
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { mayClose() }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply { mayClose() ? .terminateNow : .terminateCancel }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
