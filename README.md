# Recordline

A small macOS app that records your microphone and your system audio into one file, on two separate tracks. It can also transcribe the recording on your Mac, with speaker labels. Nothing leaves your machine.

![Recordline window](docs/screenshot.png)

## What it does

- Records the default microphone and the system audio (for example, a call) at the same time.
- Saves one QuickTime `.mov` file with two audio tracks on the same timeline. No video, no virtual audio driver, no account.
- Pause and resume cut the same interval from both tracks, so they stay in sync.
- Removes speaker echo from the microphone track. You can pick Apple voice processing or WebRTC AEC3 before you record.
- Shows live levels for both sources while the window is open. Idle monitoring never saves audio.
- Transcribes a take, or any saved two-track Recordline file, fully offline. Each track gets its own speaker labels, such as `Mic 1` or `Call 2`, and turns merge by timestamp.

## Download

1. Download `Recordline.zip` from the [latest release](https://github.com/tino-q/recordline/releases/latest) and unzip it.
2. Move **Recordline.app** to your Applications folder.
3. Open it. The app is not notarized by Apple, so macOS blocks it the first time:
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the Recordline message. Then open the app again.
   - Or run this once in Terminal: `xattr -dr com.apple.quarantine /Applications/Recordline.app`
4. Allow microphone and system audio access when macOS asks.

Works on macOS 15 or later, on Apple Silicon Macs.

## Build from source

### Requirements

- macOS 15 or later
- Xcode command line tools with Swift 6.2 or later
- `python3`, `ninja` (`brew install ninja`) and `curl`

### Build and run

```sh
make open     # build build/Recordline.app and open it
make check    # run the recording and echo cancellation checks
make release  # strip, sign and zip build/release/Recordline.zip
```

The first build downloads and verifies (SHA-256) its pinned dependencies into `build/deps`:

- [webrtc-audio-processing](https://freedesktop.org/software/pulseaudio/webrtc-audio-processing/) 1.3 and Abseil, built with Meson
- [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.5

The app is signed ad hoc. On first launch, macOS asks for microphone and system audio access.

## Transcription models

Recording does not need any model. The first time you transcribe, Recordline downloads the models with visible progress and keeps them in:

```
~/Library/Application Support/Recordline/Models
```

After that, transcription works without a network. To free the space, move the `Models` folder to the Trash. Your recordings stay. The info button next to Transcribe shows the same details.

Models: Parakeet Ultra for speech to text, and the offline pyannote Community-1 pipeline for speaker labels, both through FluidAudio. See [ModelCredits.txt](ModelCredits.txt) for credits and licenses.

## How it works

- ScreenCaptureKit captures stereo system audio.
- In Apple mode, the microphone uses AVAudioEngine voice processing. In WebRTC mode, the raw microphone goes through WebRTC AEC3 in 10 ms blocks, with the timestamped system audio as the echo reference.
- Both tracks use the capture clock. Alignment uses sample timestamps, not callback order.
- Audio goes to disk while it records. A finished take stays available if saving fails.

[DESIGN.md](DESIGN.md) has the full behavior spec.

## License

MIT. See [LICENSE](LICENSE). Third-party licenses are copied into the app bundle under `Contents/Resources/Licenses`.
