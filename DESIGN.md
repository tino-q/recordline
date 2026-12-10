# Recordline

Recordline is a local macOS 15+ app with one window. It records the default microphone and system audio to separate audio tracks in one QuickTime `.mov` file. Both tracks use the same timeline. No video, virtual driver, account, or menu bar icon is required.

## Controls

- Opening the window requests microphone and system audio access for live meters. The Microphone meter measures the processed signal. System Audio shows digital playback, not physical speaker volume. Both show peak levels, including during pause. Idle monitoring does not create a recording or save audio.
- Choose Apple or WebRTC AEC3 while idle. Apple is selected at launch. Switching restarts monitoring. The choice stays fixed during a take, including pauses. System audio stays unmodified.
- Start Recording starts the take and elapsed timer without restarting the devices.
- Pause and Resume remove the same interval from both tracks. The timer excludes paused time.
- Stop finishes the temporary recording. Save As opens the standard macOS file dialog. Cancel keeps the recording available. A successful save returns the window to its ready state.
- Discard deletes the temporary recording after confirmation. Closing or quitting must not silently discard a take.

## Implementation and failures

ScreenCaptureKit supplies stereo playback. In Apple mode the microphone uses AVAudioEngine voice processing. In WebRTC mode the engine captures raw mono audio; WebRTC AEC3 uses timestamped playback as its reference in 10 ms blocks. Both tracks use the capture clock. Neither mode plays microphone audio through the speakers or silently falls back to the other mode.

Use a native window and AVFoundation for the two-track file. Write audio to disk during capture. Use sample timestamps, not callback arrival order, to align the tracks. Show permission, capture, and file errors in the window. Keep a finished take if saving fails.

## Verification

Open the app and check its controls. Inspect an output file for two independently readable audio tracks, no video, and a shared pause-free timeline. Exercise save, cancel, and discard. Live capture requires permission from the Mac user.

To evaluate echo cancellation, play speech from another app through the speakers. Speak over it, then listen to the microphone track alone. Check whether playback is quieter while your own voice remains clear.

## Offline transcription

Transcribe works on the take just stopped, without requiring a save, or on a saved two-track Recordline `.mov`. Choosing a saved file does not require microphone or screen access. Transcription never modifies or uploads the audio.

The first transcription downloads missing model files with visible progress. Recording and launching the app never trigger a model download. Keep complete models locally across launches and app updates. On failure or cancellation, preserve the recording and allow retry. After setup, no network is required.

Process the two tracks separately. Detect multiple speakers on either track and keep the source in each label, such as `Mic 1` or `Call 2`. Merge turns by timestamp without removing simultaneous turns. Show the transcript in a selectable text window.

Recordline owns the transcript format: start, end, source, speaker label, and text. Only the transcription engine knows how to install, load, and run its models. The first engine uses FluidAudio, Parakeet Ultra, and the offline pyannote pipeline. No plug-in system or model picker.

Verify with a stopped take and a saved file. Check first-use downloads, local reuse, and speaker attribution on both tracks. Use synthetic or public speech for checks, not private calls.
