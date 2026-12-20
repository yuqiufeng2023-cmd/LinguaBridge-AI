# LinguaBridge AI v0.9.11 Build 110 Stage 7A

## Scope
Incremental change from the supplied Stage 6F ZIP. New independent foreground video-audio translation page. Existing batch media translation, screen OCR and cross-app/PiP experiments retained. No change to version/build number, no GitHub upload or cloud/Xcode compilation.

## Implementation
- `LiveVideoAudio.swift`: separate SwiftUI page, AVPlayerLayer (custom transport so a user cannot bypass subtitle gating through native scrub controls), scoped read-only file lease, original audio/video playback. Files selection, pause/continue, seek while paused, 15-second jump controls, bilingual/original/translated subtitle modes.
- Rolling 12-second source windows: native M4A extraction, existing Apple URL-based speech helper, per-cue text translation using Apple offline or an existing provider. First window buffered; prepare one following window while current one plays. `AVPlayerItem.forwardPlaybackEndTime` gates playback when next window is not ready. Seek completion checked and subtitles keyed to source timeline. No fixed total duration limit in this live path; separate legacy batch/export limits untouched.
- `LiveVideoWindow` portable policy: finite/representable time, contiguous half-open intervals, overflow-safe boundaries, per-window count and byte limits, no subtitle outside its timeline, unbounded-hour clock (batch clock intentionally unchanged).
- Generation/cancellation checks before publishing results or changing playback gates after awaits; pause/close/background cancel worker and ticker, clear visible cues and cancel Apple request; security scope retained across in-flight work, temporary audio removed by defer.
- Default device-only speech and Apple offline translation. Cloud provider credentials validated; explicit user consent required for cloud text. No automatic fallback. User may explicitly confirm one failed window's original video/audio playback without subtitles; next window resumes translation. No microphone or system-wide capture.
- Entry added to video mode; Xcode file reference, sources phase and portable Package exclusions updated.

## Static/portable tests
- New exact production `LiveVideoWindow` smoke tests: 3,601 contiguous windows spanning >12 hours, no two-hour clamp, duration/overflow/seek/last-window boundaries, active subtitle half-open intervals, rejection of overlap, duplicate ID, empty translation, excessive text and out-of-window cues.
- Full Swift production syntax parse and plist/project lint; portable regression log accompanies the archive.

## Known limitations and next work
- This is a buffered rolling experiment, not guaranteed seamless real-time playback. Initial recognition and translation take time; each window boundary may pause and reseek, especially when network or speech recognition is slow. Hard 12-second recognition cuts can split sentences or words; Stage 7B should improve segmentation, silence handling, overlapping context and duplicate removal.
- AVFoundation supports only formats/codecs the device can play and export as M4A; current path deliberately requires one audio track. Files provider/USB read access is retained but disconnects or changes to the original can cause playback failure. No universal MKV/AVI support, no additional decoder. Direct file reading, frame/voice alignment and AVPlayer exact boundary behavior require real-device tests.
- Empty recognition or error is not automatically treated as silence. Playback pauses at the failed window; explicit confirmation permits that window without captions. No continuous cross-app background audio or PiP integration in this stage. No live export/history accumulation; use existing batch mode for subtitle export.
- Only portable Swift compilation of testable code and syntax parsing were performed; Apple SDK type-check, signing, iOS install, playback, speech recognition and actual translation network calls were not performed. Verify on iOS 18–27 before marking feature production-ready.

Full portable regression suite exit status: 0 (passed).
