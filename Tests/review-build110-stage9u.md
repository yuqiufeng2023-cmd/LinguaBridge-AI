# LinguaBridge AI v0.9.11 Build 110 — Stage 9U

Baseline: exact Stage 9T archive, SHA-256 manifest checked before modifications. No version, deployment target, permissions, player, provider or signing changes.

## Reference design
- https://github.com/mik3yyy/screen-translator — ReplayKit + on-device OCR + system PiP architecture, stock iOS overlay limitations.
- https://github.com/Chedrian07/afm-screen-translator — extension/host separation and App Group communication.
- https://support.apple.com/en-gb/guide/security/seca5fc039dd/web — ReplayKit process/security model.
- https://developer.apple.com/documentation/xcode/configuring-background-execution-modes — system background modes; not a guarantee of continued execution.
Independent implementation; no third-party source or dependency imported. No fake audio keepalive or background translation authorization added.

## Changes
- New explicit `ocrDiagnostic` mode in RegionCaptureConfig, which is still diagnostic-only. It uses the chosen crop, orientation, language and existing bounded native Vision path in the broadcast extension. The original no-OCR video-callback probe remains unchanged. An OCR-diagnostic flag outside diagnostic mode is invalid.
- `SampleHandler.swift` branches immediately after successful Vision perform and session/freshness checks, without accessing recognition results. Publishes only a timestamped successful OCR-completion flag, never captured text, cue ID or stable-text evidence; no image files, microphone, API, key, translation, or history. Invalid geometry, stale work or errors do not renew the completion lease. This proves completion of a call, not that any text was recognized or accurately read.
- Shared mailbox rejects ordinary video heartbeats masquerading as OCR completion, text/cue payloads, and cross-mode flags. Diagnostic sessions cannot authorize regular translation. The 120-second start window and 12-second lease are inherited diagnostic protection, not video length limits. No fixed total duration while valid new completions continue. Old extension versions may ignore the new config flag, but cannot renew the new host probe with legacy heartbeats.
- Separate user-initiated test entry in RegionCaptureView and mode-specific explanations in PiP preview. PiP renders status and elapsed time, not captured text or translated captions. Real OCR plus status-only PiP coexistence is now a device-test harness; the production translation and real-caption PiP path remains foreground-only. System broadcast still needs explicit system authorization and may need manual stop in Control Center.

## Verification
New 9U actual portable policy and local filesystem mailbox test: 20,000 simulated completion callbacks, mode isolation, ROI and language checks, invalid text/cue/legacy flag rejection, deadline and terminal checks. 8E, 8Z, 9B, 6C and 9N targeted regressions passed; all 25 production Swift files parsed; shell syntax passed. No Apple SDK type-check, Xcode build, signing, iPhone test, actual Vision call, actual API call or GitHub push. Full historic suite not run.

## Device checklist / next
1. Start frame-only probe and OCR status-only probe separately; authorize broadcast, play a non-sensitive test video outside the app with selected language and calibrated region. Compare live elapsed counter and OCR-completion status; background/foreground transitions, pause, rotation and close. A frozen counter is not continued execution. Verify 12-second expiry after last valid completion when host is scheduled, no text in shared mailbox, no network requests, and stop broadcast manually.
2. Compare memory/thermal behavior to frame-only probe; native Vision may fail or extension may be killed, host may be suspended. No real-device evidence yet. Test on iOS 18–27 where available.
3. Before any real background caption/translation integration, verify coexistence and explicit session authority on device. Do not equate an OCR status heartbeat with recognition accuracy or live translated overlay. Preserve Apple offline and optional cloud selection without silent fallback.
