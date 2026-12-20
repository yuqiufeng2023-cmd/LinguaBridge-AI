# LinguaBridge AI v0.9.11 Build 110 Stage 7B

## Scope
Incremental update from Stage 7A, limited to live video audio playback and its portable policies. Existing screen OCR, PiP, batch/export and other features remain in place. Build 110 unchanged. No GitHub upload, Apple SDK/Xcode build or signing.

## Implementation
- Retain 12-second playback windows, extract up to 1.5 seconds before and after each window (maximum 15 seconds), use Apple file speech recognition. Assign each recognized word to the half-open playback window containing its midpoint, quantized to milliseconds, and clip its timestamps to that window. Reject invalid timestamps. No total video duration clamp is introduced.
- Native AVAudioFile Float32 PCM scan on a cancellable detached task, in 4,096-frame chunks. Only complete near-digital-zero excerpts (peak <= 0.000001, decoded duration within 100 ms and 2% of expected duration) qualify for automatic uncaptioned playback. Partial, unsupported, or failed PCM reads fall back to recognition; nonempty audio with no recognized words still requires user confirmation before uncaptioned playback. No microphone or system capture is introduced.
- Per-run exact-source translation cache, with source and previous source/translation context in the cache key for cloud translation; Apple translation uses no context. FIFO eviction, <=128 entries and <=128,000 UTF-8 bytes of combined key/value strings. This is a content-size bound, not a measured total allocation bound. No disk cache or credentials in cache keys. Reset with each new playback run. Supported cloud LLM translation providers receive previous-cue context across adjacent windows if gap <=3 seconds; providers without context support may ignore it. No context retained across empty windows, skips, file changes or separate runs.
- Avoid exact redundant adjacent seeks when player time equals the next start (CMTime comparison); retain pause/gate/resume and exact seek for all other cases. Single following window preparation and cancellation/session gating retained.

## Verification
- Added `Tests/Build110Stage7BSmoke.swift` to exercise exact portable production code: 3,601 windows spanning over 12h; shared word midpoint ownership including exact boundary; clipping; nonfinite/invalid timing rejection; strict silence and incomplete decode checks; 5,000 cache writes, eviction, oversize and different-context handling; adjacent/gapped/overlapping context checks.
- All 25 production Swift files parsed; Xcode project and five other configuration files checked with plutil (see log). Linux smoke tests compile only portable code and platform mocks, not native Apple SDK code.

## Remaining limits / risks
- Real speech recognizer may return different timestamps or text for overlapping excerpts: repeated/missing words remain possible. Sentences may still split at boundaries. Added overlap can slightly increase recognition cost/time. Automatic silence detection is intentionally strict, not a general voice-activity detector; ambient music/noise or speech in the padding still triggers recognition. Audio decode, actual speech and timing have not been tested on iPhone.
- Exact adjacent gate extension without seek may still stall on some Apple playback states; device verification required. No promise of seamless playback or reduced API usage; translation still buffers if preparation is slower than playback. Cache only saves exact matching requests within one run; translation quality may depend on engine and context.
- Native player and single audio track only; no universal MKV/AVI support, no extra decoders. Existing batch and export duration limits remain separate. Background cross-app translation and standalone audio live playback remain unfinished.
- Apple SDK type-check, Xcode build, signing, iOS 18–27 device testing and live API calls not performed. Verify speech/AVFoundation timing, transitions, pause/seek, quiet dialogue, noisy scenes, external-file disconnects, energy/thermal usage and translation quality on real devices.

Full portable regression suite exit status: 0 (passed).
