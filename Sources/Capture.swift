import AVFoundation
import ScreenCaptureKit

final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var take: Take?
    var interrupted: ((Error) -> Void)?
    private let queue = DispatchQueue(label: "local.recordline.audio", qos: .userInitiated)
    private var stream: SCStream?
    private var microphone: VoiceMicrophone?
    private var echo: WebRTCEcho?
    private var clock = CMClockGetHostTimeClock()
    private var levels = Levels()
    private var writeError: Error?
    private var streamError: Error?
    private var microphoneError: Error?
    private var now: CMTime { CMClockGetTime(clock) }


    func start(mode: EchoMode) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw RecorderError("Allow Recordline in System Settings > Privacy & Security > Microphone, then try again.")
        }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw RecorderError("Allow Recordline in System Settings > Privacy & Security > Screen & System Audio Recording, then reopen Recordline.")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw RecorderError("No display is available for system audio capture.") }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        echo = mode == .webRTC ? try WebRTCEcho() : nil
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        self.stream = stream
        try await stream.startCapture()
        let captureClock = stream.synchronizationClock ?? CMClockGetHostTimeClock()
        let microphone = VoiceMicrophone()
        do {
            try microphone.start(clock: captureClock, mode: mode) { [weak self] result in
                guard let self else { return }
                // Give separately delivered playback callbacks time to reach the reference buffer.
                let deadline: DispatchTime = mode == .webRTC ? .now() + .milliseconds(40) : .now()
                self.queue.asyncAfter(deadline: deadline) {
                    switch result {
                    case .success(let sample): self.append(sample, source: .microphone)
                    case .failure(let error):
                        if self.microphoneError == nil {
                            self.microphoneError = error
                            DispatchQueue.main.async { self.interrupted?(error) }
                        }
                    }
                }
            }
            self.microphone = microphone
            try queue.sync {
                if let error = microphoneError ?? streamError { throw error }
                clock = captureClock
            }
        } catch {
            microphone.stop()
            self.microphone = nil
            try? await stream.stopCapture()
            self.stream = nil
            throw error
        }
    }

    func record(into take: Take) {
        queue.sync {
            writeError = nil
            self.take = take
            take.resume(at: now)
        }
    }

    func readLevels() -> Levels {
        queue.sync {
            defer { levels = Levels() }
            return levels
        }
    }

    func pause() { queue.sync { take?.pause(at: now) } }
    func resume() { queue.sync { take?.resume(at: now) } }
    var elapsed: Double { queue.sync { take?.elapsed(at: now).seconds ?? 0 } }

    func stopMonitoring() async {
        microphone?.stop()
        microphone = nil
        if queue.sync(execute: { streamError == nil }), let stream {
            try? await stream.stopCapture()
        }
        stream = nil
    }

    func finish(_ take: Take) async throws {
        queue.sync { take.pause(at: now) }
        // A tap may deliver up to 400 ms of pre-stop audio in its next packet.
        try await Task.sleep(for: .milliseconds(450))
        try queue.sync {
            self.take = nil
            if let writeError { throw writeError }
            try take.closeTracks(at: now)
        }
        try await take.export()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        append(sampleBuffer, source: .system)
    }

    private func append(_ sampleBuffer: CMSampleBuffer, source: Source) {
        guard writeError == nil, sampleBuffer.numSamples > 0 else { return }
        do {
            let output: CMSampleBuffer
            switch (echo, source) {
            case (let echo?, .microphone):
                guard let cleaned = try echo.clean(sampleBuffer) else { return }
                output = cleaned
            case (let echo?, .system):
                try echo.render(sampleBuffer)
                output = sampleBuffer
            case (nil, _): output = sampleBuffer
            }
            try levels.observe(output, source: source)
            try take?.append(output, source: source)
        }
        catch {
            writeError = error
            DispatchQueue.main.async { self.interrupted?(error) }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.streamError = error }
        DispatchQueue.main.async { self.interrupted?(error) }
    }
}
