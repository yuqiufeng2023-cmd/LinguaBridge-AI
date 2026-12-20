# LinguaBridge AI v0.9.11 Build 110 Stage 8E

## Scope
Incremental changes from the verified Stage 8D source package. Production changes confined to `LinguaBridge/RegionCaptureChannel.swift` and `LinguaBridge/RegionPiPPreview.swift`. No new decoder, background execution path, permission, provider, OCR or audio processing. Build number retained.

## Findings and changes
- The previous diagnostic renderer checked broadcast status only after playback and renderer readiness guards; it could miss terminal status while playback was paused or the display layer was backpressured. The new diagnostic watchdog runs independently of those gates and also before prepare/start and on system-confirmed start.
- The original 120-second arming window must produce the first valid video frame. Each distinct fresh diagnostic video callback renews a 12-second monotonic lease based on the original frame age. Duplicate reads, start/resume lifecycle-only events and paused states cannot renew it. Fresh stopped events, revoked or replaced config, backward clocks, conflicting or reordered snapshots and expired leases terminate the diagnostic run. A new preview is required after termination. The 12-second value is a conservative diagnostic choice, not a limit on video duration or real translation sessions.
- The native renderer permanently rejects a delayed attachment after its model is closed. Diagnostic status is explicitly cleared on close; controller, display image, audio configuration and matching configuration cleanup follow the existing close path. A replacement configuration is not revoked by the matching cleanup method.
- Normal region capture and real-caption PiP remain mutually exclusive. No real translated content crosses into the synthetic diagnostic. No fixed total duration is introduced for a diagnostic that keeps receiving valid callbacks. System scheduling can delay detection/cleanup, and system broadcast may require manual stop in Control Center.

## Verification
New Stage 8E portable smoke test passed, including 172,800 simulated video callbacks over 24 hours, first-frame expiry, old-frame replay, paused heartbeat, age-adjusted renewal, invalidation and clock rollback. Stage 6C and Stage 8B impacted tests passed independently. All 25 production Swift files passed Swift parser checks; plist, entitlement and privacy manifest parsing passed. See the regression log for full suite status. Added `Tests/device-checklist-build110-stage8e.md`.

## Remaining limits
No Apple SDK type-check/build, signing, iPhone test, actual cloud call or GitHub upload. Synthetic coexistence is a device-test harness; actual simultaneous cross-app OCR and translated PiP display are still unfinished. Real iOS capture/renderer scheduling, OS suspension, overlay feedback and native resource cleanup require device validation. The existing 20-second foreground one-shot real-caption preview remains separate. Next: isolate a bounded real-caption transport/consumer contract while keeping simultaneous live capture disabled until verified; avoid silently using cloud APIs or treating PiP as guaranteed background execution.

Full portable regression exit status: 0 (passed).
