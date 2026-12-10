import AppKit

@MainActor
final class TranscriptSheet {
    private let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 550, height: 340), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    private let status = NSTextField(labelWithString: "Preparing transcription…")
    private let text = NSTextView()
    private let action = NSButton()
    private let copy = NSButton()
    private let process = Process()
    private var cancelled = false
    private var working = true

    func present(file: URL, on parent: NSWindow, didClose: @escaping () -> Void) {
        panel.title = "Transcript"
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        text.isEditable = false
        text.isSelectable = true
        text.isRichText = false
        text.font = .systemFont(ofSize: 14)
        text.textContainerInset = NSSize(width: 8, height: 8)
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        action.title = "Cancel"
        action.target = self
        action.action = #selector(closeOrCancel)
        copy.title = "Copy Transcript"
        copy.target = self
        copy.action = #selector(copyText)
        copy.isEnabled = false
        let stack = NSStackView(views: [status, scroll, NSStackView(views: [copy, action])])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = panel.contentView!
        content.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16), stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16), scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)])
        parent.beginSheet(panel) { _ in didClose() }
        Task { await run(file) }
    }

    @objc private func copyText() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text.string, forType: .string)
    }

    @objc func closeOrCancel() {
        if working {
            cancelled = true
            action.isEnabled = false
            status.stringValue = "Canceling…"
            if process.isRunning { process.terminate() }
        } else { panel.sheetParent?.endSheet(panel) }
    }

    private func run(_ file: URL) async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Recordline-transcript-" + UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
            working = false
            action.title = "Done"
            action.isEnabled = true
            if cancelled { panel.sheetParent?.endSheet(panel) }
        }
        do {
            if cancelled { return }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RecordlineSpeech")
            process.arguments = [file.path, directory.path]
            let pipe = Pipe()
            process.standardOutput = pipe
            try process.run()
            // Drain stdout until exit, including on cancellation. Only the helper's status lines reach the UI.
            for try await line in pipe.fileHandleForReading.bytes.lines where line.hasPrefix("Recordline: ") && !cancelled {
                status.stringValue = String(line.dropFirst("Recordline: ".count))
            }
            process.waitUntilExit()
            if cancelled { return }
            guard process.terminationStatus == 0 else {
                let detail = try? String(contentsOf: directory.appendingPathComponent("error.txt"), encoding: .utf8)
                throw RecorderError(detail ?? "The transcription engine stopped (code \(process.terminationStatus)).")
            }
            let data = try Data(contentsOf: directory.appendingPathComponent("transcript.json"))
            let turns = try JSONDecoder().decode([TranscriptTurn].self, from: data)
            text.string = turns.map(\.line).joined(separator: "\n\n")
            status.stringValue = turns.isEmpty ? "No speech detected" : "Transcript · \(file.lastPathComponent)"
            copy.isEnabled = !turns.isEmpty
        } catch {
            if process.isRunning { process.terminate(); process.waitUntilExit() }
            status.stringValue = "Cannot transcribe recording"
            text.string = error.localizedDescription
        }
    }
}
