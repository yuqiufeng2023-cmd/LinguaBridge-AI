# Build110 Stage16D-1 — weak speech admission, pre-roll and diagnostic

Baseline: Stage16C3 review ZIP. No production iOS build, real vendor calls or device recording.

## Production changes
- `LockedAudioBoundary` separates low-level stationary/quiet noise learning from unknown weak syllables. Only near-floor quiet windows or sustained stationary loud windows can update the floor; existing loud stationary adaptation and normal pause/hard-cap logic retained. Added bounded quiet-room weak waveform escape hatch (RMS >= max(10, floor*1.6), RMS <24, floor <=12, crest >=1.35), including injected VAD false negatives. These thresholds are heuristics, not human-speech proof. Actual 24kHz PCM is never amplified or modified; native detector remains optional and uses existing 8kHz 20ms analysis.
- `LockedSpeechGate`: idle retained pre-roll 800ms rather than 400ms (plus current frame at admission). Existing 60ms ordinary admission and adjacent 40ms short reply requirement retained; no indiscriminate single-click rescue. Weak-input diagnostic after 600ms of unclassified weak energy, clears on speech/quiet/commit. Real gate evidence replaces constant `hasSignal:true` on commit. This does not identify all noise or reject all hallucinations.
- `LiveController` exposes the weak-input hint in existing capture diagnostics. No default VAD preference, transport format, provider, audio session mode or other features changed.

## Verification
- Direct production API.swift + LiveProtocol.swift Stage16D1: 112 assertions, including synthetic 200Hz low-amplitude signals with/without injected negative VAD, stationary weak background, DC, digital silence, exact 800ms retained PCM and short-tail accounting. Synthetic audio is not a recognition-quality benchmark.
- LiveSmoke, Feature103Smoke, Stage10B (1000 short-reply simulations and 100 repeated replies), Stage13C and LockedControllerSmoke all ran successfully; controller uses Apple platform substitutes. All 25 production Swift files parsed; 55 build-policy tests passed. No native WebRTC execution on Linux; no full historical regression rerun.
- CI/local smoke wired to new direct test. Original archive entries retained; prior version unchanged.

## References
- https://developer.apple.com/documentation/avfaudio/avaudiosession/mode-swift.struct/measurement
- https://github.com/dpirch/libfvad/blob/master/include/fvad.h
- https://github.com/reedom/VoiceActivityDetector

## Remaining
- C-01/C-09/C-15 partial: actual weak/fricative/short Italian and Chinese speech, noise rejection and false-ASR rate need device evaluation. Longer pre-roll increases submitted audio per admitted segment and may increase cost; no silent idle upload added. Actual native VAD behavior and stop-tap race remain. No automatic gain, false-positive removal or dialect recognition improvement claimed.
- Next 16D-2: socket heartbeat, capture/event watchdog, reconnection semantics and stale callback isolation. Other audio interruption, switching and echo issues remain open. No GitHub upload.
