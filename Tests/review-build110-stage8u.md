# LinguaBridge AI v0.9.11 Build 110 — Stage 8U

Base: complete Stage 8T archive. No GitHub push or Xcode/iOS SDK compilation.

## Changes
- Extend the existing main-actor MediaWorkerGate across app microphone recognition, cloud realtime interpreter, text-to-speech and experimental native PiP preparation. Imports, media translation and burned subtitle export retain the same gate. A conflicting operation is refused with a manual-retry message; this is deliberately conservative, even for import/export that might not use the audio session. Text-only translation is unaffected.
- Speech acquires after permission/recognizer validation and stopping its own playback; releases on startup failure, stop/cancel and matching playback completion. An outdated controller cannot deactivate a newer owner's audio session. The resource-safety fallback cancels local resources and schedules owner-checked deactivation/release on the main actor.
- Live controller acquires before clearing previous captions, hands ownership off only after validation, returns the lease on denied permission/early validation failure, checks cancellation after sending setup, and releases only its own token after stopping engine and invalidating socket/session. Existing reconnect attempts reacquire; if another feature is busy the reconnect terminates with explicit status. Does not wait for native network teardown or guarantee no in-flight network requests.
- Experimental PiP preparation acquires the same gate, including when a previously deactivated mic left a recording category; restore checks both explicit owner and expected system configuration. Normal close/reset releases even if previous configuration was invalidated. No new concurrent real PiP/OCR permission, ReplayKit microphone coordination or background execution support.

## Verification
The exact production ordinary SpeechController and LiveController compiled with Linux platform mocks (Swift 5 language mode) and ran their full existing controller harnesses with added conflict/handoff/denied-permission/stale-stop checks. Stage 8R, 8S, 8T portable tests rerun. All 25 production Swift files parsed; 6 shell scripts checked. Results in build110-stage8u-test.log. PiP integration source-reviewed and syntax parsed only. No actual Apple audio session, recognition or PiP call was executed on iOS. Full historical smoke suite not rerun.

## Remaining
- Native async stop and playback callbacks may outlive Swift wrappers; the gate prevents stale app-level ownership changes, not actual OS-level concurrent resources. PiP releases after requesting native stop; actual stop acknowledgement and unusual lifetime teardown need device testing. Deactivation is best effort, and external apps/system interruptions are not controlled by this gate.
- Ordinary playback outside the listed controlled features, ReplayKit extension in another process, native recording cancellation, app lifecycle, 24-hour memory/RSS and network drain remain to be tested. No fixed total duration limit added to live file playback.
- Stage 8V: audit stop acknowledgement and network-drain behavior, media-service reset handling, and frozen global engine settings across resumed tasks. Avoid automatic replay of ambiguous/billable requests.
