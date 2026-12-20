# Stage 11J device checklist (not yet run)

- iOS 18 and latest supported iOS: build with Xcode, verify entitlements, install and start PiP demo.
- Demo/fixture/diagnostic: verify clock and status still change, pause and resume, no raster reuse across different text.
- Foreground real caption/live caption: pause clears image; resume shows only authorized current cue; expire or leave foreground while paused/backpressured.
- Dynamic Apple and explicitly authorized cloud: pause/revoke/resume, same-text new cue, mailbox replacement before enqueue, native task cancellation and feedback lease.
- Inject raster/sample errors and renderer failure: one isolated error recovers on later tick, third within 10 seconds closes; full queue alone does not close.
- Memory warning: verify cache release, dynamic experiment stops as before; verify UI status, system stop acknowledgement and audio ownership.
- Background and interruption: switch apps, check system-confirmed PiP refresh, OS suspension, late callbacks, route changes and media reset. Do not use sensitive test captions.
- Compare CPU, power, allocations, subtitle flicker against 11I on identical non-sensitive recordings. Verify 11I video OCR experimental switches and normal playback unchanged.
