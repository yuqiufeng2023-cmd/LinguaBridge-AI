# LinguaBridge AI v0.9.11 Build 110 Stage 7C

## Scope
Incremental changes on Stage 7B for independent foreground local audio playback translation. No GitHub push, Xcode build, signing, or added playback engine. Version/build unchanged.

## Implementation
- Separate audio and video modes use independent `StateObject` jobs and `AppStorage` namespaces. Existing four video preference keys remain byte-for-byte unchanged. Audio defaults to Apple translation, Italian to Simplified Chinese and device-only speech recognition. Cloud consent remains per-view and is reset on engine changes.
- Audio entry on audio tab, separate from batch audio processing. Files picker accepts audio/data and verifies native playability, export support, finite duration, exactly one audio track and no video tracks. Video requires one audio track and at least one video track. Audio displays file name, static waveform symbol (not actual signal waveform), source/translated/bilingual text, timeline and pause/seek controls. No video renderer in audio mode.
- Both reuse Stage 7B rolling 12-second playback windows, padded recognition, conservative digital silence detection, bounded per-run translation cache, timestamped cue display, buffering gate and cancellation. No fixed total duration cap for live playback. Batch limits are unchanged.
- Audio interruption and output route loss stop running translation/playback; no automatic resume. Settings changes invalidate failed-window skip eligibility and dismiss its confirmation. Invalid same-language and stale skip requests give explicit errors. Foreground-only policy is retained.

## Verification
- New portable regression directly tests all track count combinations -1...4, eight distinct storage keys including exact legacy video keys, and 7,201 rolling windows spanning 24 hours plus 125 ms. Passed.
- All production Swift files parsed with Swift frontend; Xcode project, plist, entitlements and privacy manifest passed plutil validation.
- See accompanying test log for full regression results. Native SDK type checking is not performed by Linux syntax or portable tests.

## Remaining limits / risks
- Real audio files (M4A, MP3, WAV, AAC, WhatsApp OGG/Opus and others) require native AVFoundation playback/export verification. OGG/Opus or files containing artwork as a video track may be rejected; conversion may be required. No direct share extension.
- The displayed waveform icon is illustrative only. No cumulative live transcript, standalone live audio subtitle export, TTS dubbing, cross-app/background sound translation or universal codec support is added.
- Apple file speech and Translation SDK behavior, precise timing, audio interruptions/route changes, security-scoped external storage, battery/thermal behavior, audio session category and real provider calls still require iOS device testing. Playback is buffered rather than guaranteed seamless.

Full portable regression exit: 0 (passed).
