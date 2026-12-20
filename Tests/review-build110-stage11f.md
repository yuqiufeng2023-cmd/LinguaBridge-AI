# LinguaBridge AI v0.9.11 Build 110 — Stage 11F

Baseline: exact Stage 11E ZIP, 417 files, 416 SHA-256 manifest entries verified before changes. Original archives unchanged.

## References and decisions
- Subtitle Edit video OCR documentation: https://github.com/SubtitleEdit/subtitleedit/blob/main/docs/features/video-ocr.md — sampling frequency trades precision against processing load. Independently implement a bounded, candidate-only schedule for foreground playback; no source code copied.
- Apple AVAssetImageGenerator time tolerance: https://developer.apple.com/documentation/avfoundation/avassetimagegenerator/requestedtimetolerancebefore — requesting zero tolerance can add decoding delay. Keep the existing 0.1 s tolerances, rotation handling, and 1920 px maximum.
- Apple's AVPlayerItemVideoOutput and public Swift sample https://github.com/ooper-shlab/AVBasicVideoOutput-Swift demonstrate a possible future playback-buffer path. Deferred because transform, protected media, frame availability and SDK/device behavior require validation. No new dependency or player engine.

## Production changes
- RegionSubtitleGate exposes read-only awaitingConfirmation, true only after one nonempty normalized observation. Admission still requires two distinct accepted frames; duplicate frames do not confirm a cue. No new provider retry, switching, concurrent OCR or translation work.
- RegionVideoScanCadence retains the existing 450 ms post-work rest for stable or empty text, pause/buffer, stale evidence, and recovery. Only a fresh candidate awaiting its second observation in normal playing state gets a 450 ms target start-to-start interval, with a minimum 150 ms post-work rest. Monotonic uptime, invalid input fallback, no catch-up bursts. Example: at 250 ms processing, rest is 200 ms instead of 450 ms; this is scheduling arithmetic, not measured subtitle latency. Shorter waits can increase local OCR load and may naturally increase translation requests for previously missed cues. Existing serial ownership, cancellation, stale-response rejection, cache and local failure backoff are unchanged.
- The delayed main-queue seek event no longer clears fresh evidence already authorized by the current synchronous playback epoch. Old epoch evidence remains rejected. This is a conservative guard rather than a guarantee of native notification ordering.
- Fullscreen page layout, caption styling, all translation engines and the separate audio/video-audio pipelines remain unchanged. No total playback duration limit, new permission or cross-app ability.

## Verification
See build110-stage11f-test.log. Production portable cadence and gate compiled and tested with 20,001 elapsed inputs and 20,000 simulated two-frame and seek isolation cycles; Stage 11E/11D/9Q/9R/9S regressions, production Swift parser and shell syntax passed. The native UI event integration is syntax checked only; no iOS SDK type-check, Xcode build, signing, actual cloud or Apple translation, real device or GitHub upload. No full historical suite.

## Next
Measure short-cue capture and time-to-caption, battery and OCR counts on real iPhone/iPad. Then consider a native AVPlayerItemVideoOutput fast path or persistent presentation settings and refine cross-app PiP within system limits. No guarantee that short captions will all be recognized, flicker eliminated, or API use unchanged.
