# LinguaBridge AI v0.9.11 Build 110 — Stage 8X

Base: recovered exact 225-file Stage 8W ZIP (654656 bytes). Version, deployment target, permissions, native player and provider policies unchanged.

## Production changes
- MediaWorkerGate now supports one distinct subordinate worker token. The process-wide gate remains occupied until both root and child have exited, in either order. A released parent cannot create a child. Duplicate/stale releases cannot free an unrelated worker. Existing single-owner API and semantics remain unchanged when no child exists.
- Foreground video-region OCR file opening and scan worker now acquire the shared media gate. Translation gets a separate child token, released from worker defer; scan exit cancels its request without prematurely freeing the gate. File opening retains its task handle across close/cancel until actual Swift task exit. Foreground loss cancels in-flight opening; publication requires current generation and active scene. Conflicts report an explicit retry message. Plain video playback while OCR is not active is not locked by this change.
- Broadcast region foreground translation acquires the same process-wide gate on explicit enable. A subordinate token holds ownership for each pending translation. Stop, background and invalidation revoke the parent; the pending worker's defer releases the child. No cloud request is retried or switched automatically. The capture extension, shared mailbox and native PiP teardown are unchanged.

## Validation
Four portable suites passed (8X, 8T, 8R, 8Q). The new test executes the production gate with a cancellation-ignoring child, both release orders, 10,000 ownership cycles and stale/duplicate releases. 25 Swift production files passed frontend syntax parse and 6 shell scripts passed syntax checks. Added new test to full Linux runner; entire historical suite not rerun. No iOS SDK type-check, official Xcode build, signing, live API calls, GitHub push or device testing.

## Remaining / next
This is main-app process arbitration for the participating Swift operations, not cross-process ownership or a guarantee of native/remote cancellation. If a Swift worker never exits, the gate stays occupied until app restart. ReplayKit extension and PiP native start/stop lifecycle, normal unowned playback, remaining cloud authorization paths, network checkpoint/resume and real device memory/background/temporary-file cleanup remain for review. Continuous background cross-app OCR translation with floating subtitles is not implemented. No fixed total duration limit added to live playback. Next: Stage 8Y, native PiP retiring controller and audio ownership / capture cleanup review, then network-resume and remaining consent audits.
