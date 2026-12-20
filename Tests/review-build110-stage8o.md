# Build 110 Stage 8O — playback and capture lifecycle follow-up

Baseline: Stage 8N complete archive. No version, entitlement, translation provider, audio/video feature split, or video duration limit changes. No GitHub writes.

## Findings and changes
- PiP checks the shared AVAudioSession category, mode and options during start, polling and native start completion, with an immediate recheck on route changes. On a mismatch, discard the previous configuration and stop the renderer rather than deactivate or restore over another feature's audio setup. Existing interruption and media-services-reset handling remain. Matching configuration cannot establish exclusive audio ownership or active state; actual same-configuration conflicts and native scheduling require device tests.
- Wrap individual synthetic/foreground-authorized caption sample rendering and enqueue in an autorelease pool to bound temporary UIKit/CoreGraphics object lifetime. This does not cap the system's internal rendering allocations; backpressure and existing caption authorization remain unchanged.
- ReplayKit duplicate pause/resume callbacks no longer repeatedly clear stability evidence, reset the timestamp/throttle, or publish misleading fresh lifecycle events. Actual transitions still reset exactly as before. No automatic restart of system recording after a terminal interruption; user confirmation remains required.
- Local audio/video playback now measures lack of forward progress against a monotonic 30-second watchdog and a high-water position within each awaited playback window. Timestamp oscillation, repeated polling, or a suspended polling task cannot continually renew this watchdog. A timeout only applies to a stalled window, not the length of a progressing video. Existing two-millisecond end-rounding allowance is unchanged.
- Reviewed existing bounded translation cache and single-window preparation. Cache remains per playback run with existing context keys; a manual restart or retry may still repeat already billed requests. No cross-session cache or automatic retry is added, and zero duplicate billing is not claimed.

## Verification
Swift 6.2.1 Linux, Swift 5 source mode. Stage 8O test passed: 4000 repeated transition checks, monotonic stall boundary and oscillation, invalid clocks, progress reset, and simulated 24-hour advancing playback (not an actual hardware endurance test). Ten targeted existing test groups (7A–7D, 8B, 8E, 8J–8L, 8N) passed in separate commands. All 25 production Swift files parsed and smoke shell syntax passed. No full smoke suite rerun. See `build110-stage8o-test.log`.

## Remaining native validation
Apple SDK typecheck, Xcode build, signing and iPhone tests remain unperformed. Test PiP and other audio features switching configurations, same-configuration/activation conflicts, interruption/reset, Bluetooth route changes, delayed native callbacks, ReplayKit pause/resume and end, actual system-window cleanup, long media playback and process memory. No real concurrent OCR/PiP or background translation is enabled. No real network provider usage or billing validation.
