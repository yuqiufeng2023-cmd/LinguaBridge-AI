# Build 110 Stage 8K — isolated capture mailbox and restart fencing

Baseline: Stage 8J complete archive. Changes: RegionCaptureChannel.swift, BroadcastOCR/SampleHandler.swift, RegionCaptureView.swift, Stage 6E raw-mailbox test fixture (updated path only), new Stage 8K portable test and smoke-script entry. No build number, project configuration, entitlement, translation engine, audio/video, or PiP authorization changes.

## Implementation
- Each fresh host-created UUID has `region-session-<UUID>/latest.json`; the former shared `region-latest.json` is ignored, and capture artifacts are removed on arm/stop. Non-capture files are preserved. No legacy mailbox fallback: update app and extension together.
- The host revokes configuration first, then removes only recognized capture artifacts. An old atomic write cannot recreate a removed session directory, and cannot overwrite a different UUID's mailbox. File removal failure is reported; subsequent arm retries cleanup. This is not a multi-host CAS mechanism; one main-host configuration writer and fresh UUIDs remain assumptions.
- The extension must claim the configured session through atomic POSIX mkdir. Claims persist until host revocation, including after extension crash or normal end. A duplicate instance is rejected before receiving an owned session or publishing. Recovery is deliberately explicit: stop the system broadcast, clear stale configuration if needed, prepare a new session. An extension that crashes before emitting a terminal snapshot may leave a fresh last snapshot readable until its existing 4-second freshness limit; the Stage 8J host watchdog remains in place. No autonomous restart, no automatic cloud approval restoration.
- Native Apple APIs remain unverified; portable tests do not model ReplayKit scheduling, protected content, app suspension, filesystem protection or iOS system UI. No claim that real concurrent PiP/OCR or background translation is enabled.

## Device readiness checklist (not yet executed)
1. Build app and embedded ReplayKit extension together with matching App Group signing on an iPhone. Verify preparation and system picker, normal start, supported landscape/portrait calibration, pause/resume and normal stop.
2. Start a session, terminate the broadcast or reproduce an extension crash via supported debugging. Attempt restart without fresh preparation: expect rejection; do not restore cloud authorization. Stop in Control Center and explicitly rearm: expect normal new session.
3. Stop immediately after a recognition frame; rapidly rearm. Verify no prior text or translation appears. Exercise missing/corrupt shared configuration and orphan cleanup; verify unrelated app-group files survive.
4. Exercise screen lock, background/foreground transitions, Control Center, system recording interruption and orientation changes. Verify no stale output or silent cloud consent reuse. Note that the host may be suspended.
5. Run the synthetic no-text PiP/broadcast coexistence probe and normal standalone PiP. Verify no pixels/text/network in diagnostic mode; verify real OCR and real PiP remain mutually excluded. Check audio interruption and media-services reset.
6. Run sustained 30-minute and multi-hour sessions on supported hardware. Monitor memory, thermal state, frame delivery and stop cleanup; record actual iOS version, elapsed time, power usage and any unexpected termination without storing private screen content. A simulated test is not evidence of device endurance.

## Verification
Stage 8K passed 100 generations with 16 concurrent claim attempts each, exactly one winner per generation; rejected duplicate/restart and out-of-window claim, stale writes and same active UUID rearm; proved separate mailboxes, legacy mailbox ignored, corrupt orphan cleanup and unrelated-file retention. Simulated revoked write exercised the real filesystem, not ReplayKit itself. Six adjacent smoke groups (6C, 6E, 8A, 8B, 8E, 8J) all exited zero. All 25 production Swift files parsed; 5 property-list/entitlement/privacy files parsed; shell syntax passed. No full-suite rerun, Apple SDK type check, Xcode build, upload or device test. See build110-stage8k-test.log.

## Next
Stage 8L: readiness audit of all Stage 8 changes, configuration migration and complete portable regression; prepare an explicit native build/device verification gate before any real concurrent capture/PiP work.
