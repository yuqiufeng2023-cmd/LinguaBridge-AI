# Stage 16D-4B — parallel text-only direction handoff

Baseline: Stage16D4 review ZIP. User explicitly asked that C-03 not be skipped. This is a material implementation for manual opposite-direction text-only turns, not proof of seamless physical capture in all modes.

## Production changes
- `LiveController.queueReverseCapture`: on explicit opposite-direction tap, close the old capture admission gate, remove old tap, and install a new tap on the same engine with a separate converter, capture-accounting latch and AsyncStream. No reconfiguration of the audio session or second simultaneously running engine; when the previous engine is already stopped (e.g. finish was tapped earlier), restart it only after the new tap is installed. Old converter tail drains independently; stale old input cannot enter the new stream. Old network/text translation stays intact.
- Keep the existing root MediaWorkerGate token while old turn normally completes, including the inactive UI-launch boundary. Do not retain or consume the new capture after abnormal completion, paused locked translation, route change, media reset, cancellation, timeout, or capture error. Explicit same-direction queue replaces/discards opposite-direction capture instead of relabeling it. Clearing screen and leaving page cancel staging. The owner is released if next launch validation fails or pending staging expires.
- `NextCapture` binds the new PCM to the old configuration and opposite language pair. Verify same backend, model, provider, credentials, prompt, noise setting and opposite source/target, matching input format, active engine and remaining budget. No second upload to old socket; no transport consumer while pending. Adopt the independent pipe once; existing ready gate opens its budget, then sends original-order data to the new socket. Ordinary initial/reconnect paths unchanged. New handshake allowance remains at most 4 seconds and is also capped by remaining staging time.
- Total staging limit (including old drain and next handshake): 12 seconds, 240 chunks and sampleRate*2*12 bytes (e.g. 576,000 bytes for 24 kHz mono PCM). Any one limit may be reached sooner; discard rather than silently dropping audio. UI displays Chinese/Italian local capture and explicit failure. No file persistence, no automatic replay or second simultaneous paid worker.
- Playback mode (with synthesized audio) retains prior conservative behavior, because concurrent listening could ingest playback. Automatic language-pair mode is not changed. Tap replacement and native input startup can still cause a short gap; long old drains beyond the bounded window require repeating speech. Real microphone continuity, native engine/tap route behavior, provider handshake and AEC not proven. C-03 remains open for those limitations and playback-mode work.

## Verification
- 576 Stage16D4B assertions using the production controller extracted for Swift compilation and tagged PCM simulated in AVFAudio mocks: old/new tap exclusion, byte and timestamp accounting, old caption retention, ownership across inactive boundary, opposite-direction validation, single adoption, ordered data, stale callback/ready, cancellation, route change, expiry, reset, mismatch and old failure. Actual start mismatch/expired launch rejects before socket creation; successful adoption path is tested directly, not a real vendor handshake.
- Stage16D1 112, Stage16D2 4,023, Stage16D3, Stage16D3B 215, Stage16D4 50 prior assertions passed; full LockedControllerSmoke completed with exit 0 (simulated audio, local HTTP fixtures). Build policy suites 55 passed. No Xcode or real API calls. CI adds dedicated smoke script.

## References
- https://developer.apple.com/documentation/avfaudio/avaudioengine
- https://developer.apple.com/documentation/avfaudio/avaudionode
- https://developer.apple.com/documentation/swift/asyncstream/continuation/bufferingpolicy

Next: Stage16D-5 interruption/recovery; keep playback handoff/physical continuity as an explicit C-03 follow-up, not a closed item. No new dependency, no GitHub upload, no signing/IPA.
