# Stage 11P device checklist (not run)
- Build the app and ReplayKit extension in Xcode. Test foreground Italian to Chinese with Apple and explicitly authorized cloud translation.
- Return a mocked cloud response just before and after the 15-second cutoff; check old result never appears after expiry even if the main actor is temporarily busy.
- Delay native language availability and native translation separately; verify cancellation, caption clearing and retained native call ownership.
- Change cue, pause, revoke cloud permission, switch engine, background or close while translating. Verify no stale caption, new request or automatic provider fallback.
- Simulate cancellation-insensitive provider: no replacement child while the Swift task is retiring; check the existing native call gate capacity independently. Confirm already-sent requests may still be billed.
- Resume by explicit user action after cleanup; test continuous operation with many successful requests. No new total session/video limit.
- Confirm dynamic PiP and one-shot return behavior unchanged. Measure actual timeout latency, foreground poll timing, subtitle latency and power use on device.
