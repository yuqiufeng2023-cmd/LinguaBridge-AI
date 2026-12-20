# Stage 16D-7 — bounded playback-mode direction handoff

Baseline: Stage16D6, original 759 SHA-256 entries verified in baseline tree. No dependency addition, feature removal, real vendor request, GitHub upload, signing or Xcode build.

## Production changes
- Explicit opposite-direction tap in native realtime playback mode can install a distinct next-turn capture tap on the existing engine while the old network turn or queued playback drains. Only running voice-processing engine with all output ports wired headphones or Bluetooth HFP qualifies. A2DP, LE and USB retain serial handoff; old private-route safety remains. No automatic direction detection or second paid worker. Existing 12 s / 240 chunks / rate-dependent byte cap and handshake bounds remain.
- Reuse the old player and engine, preserve old confirmed playback and captions. Cancelling next capture removes only its tap without stopping a still-needed old playback engine. Abnormal old close immediately discards next buffer while confirmed audio may drain. Old completion epochs are isolated; previous transport cannot consume the next stream. Recheck route/AEC at staging, retention, validation and ready before consuming staged PCM. Route changes, lost AEC, old failure, expiry or interruptions discard staged PCM; no automatic replay. UI explains eligibility and residual echo.
- Updated prior playback fallback test to use serial-only A2DP, and test-only mocks now provide Float32 buffers and playback completion callbacks. CI adds dedicated smoke script.

## Verification
- 138 new assertions passed using exact extracted production LiveController and simulated AVFAudio; OpenAI/Gemini rates, wired/HFP, before/after old drain, tagged old/new PCM, actual simulated playback callback, stale callbacks, cancellation, skip, serial fallback, route/AEC failure, abnormal close, expiry, pre-adoption and pre-ready route changes and interruption. Mocks do not perform real acoustic AEC or vendor network handshake.
- Stage16D1 112, Stage16D2 4,023, Stage16D3, Stage16D3B 215, Stage16D4 50, Stage16D4B 576, Stage16D5 188, Stage16D6 255 all passed. Four Python policy suites 16+9+10+20=55 passed; all 25 production Swift files parsed. Full LockedControllerSmoke timed out on this run, no result claimed. Native iOS typechecking, physical capture continuity and acoustic echo remain unverified.

## Sources
- https://developer.apple.com/documentation/avfaudio/avaudioionode/setvoiceprocessingenabled(_:)
- https://developer.apple.com/documentation/avfaudio/avaudioionode/isvoiceprocessingenabled
- https://developer.apple.com/documentation/avfaudio/responding-to-audio-route-changes
- https://developer.apple.com/videos/play/wwdc2019/510/

## Remaining
- C-03 and C-04 stay open for physical tap gap, residual echo and route-notification timing, real vendor handshake and >12-second wait; no guaranteed seamless duplex on arbitrary headsets or speakers. Keep manual direction policy. No actual recognition-rate claim. Continue Stage16E screen translation/PiP, with device validation later and full controller regression retest.
