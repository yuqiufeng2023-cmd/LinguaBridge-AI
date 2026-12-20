# Stage 16E-2 — PiP retirement recovery
Baseline Stage16E1 (769 hashes checked). Two production Swift files modified; no new dependencies or cloud build.

## Changes
- Independent MainActor retirement task survives SwiftUI dismissal; controller identity checked on each tick. At most two stop retries (3s/8s with minimum spacing), only if active and not suspended; 15s deadline then actionable warning. Manual retry starts a new bounded window; old owner remains exclusive until terminal callback. No automatic release on timeout.
- Native willStop revokes caption authority at animation start, avoids recursive stop; terminal callback cancels recovery. Suspended controller still needs acknowledgement. Duplicate late-start callbacks cannot repeatedly stop. New prepare can request recovery of prior owner. Audio restoration skipped if configuration changed during polling.
- CI stage16e2 portable smoke and source wiring checks added.

## Tests
13617 production-policy/media-gate simulated assertions and 10 static wiring checks passed twice. Stage8N, 8X (10000 cycles), 8Y (16000), 9V and 9W (20000 each), Stage16E1 (86423 plus 15 mock-handler assertions) printed PASS. Python build-policy suites 16+9+10+20 passed in independent runs. The parallel aggregate shell reported nonzero despite individual PASS logs, and a sequential aggregate timed out after first three Python suites; individual Python suite runs returned 0. No native AVKit runtime tests. Full historical controller suite not rerun.

## Remaining
B-01/E-12 partial: if AVKit never sends terminal callback, gate intentionally stays held; user may close PiP via system and retry, or restart app. Native animations, suspension, reentrancy, real resource release and iOS typechecking remain unverified. No promise of immediate clearing on system suspension. E-01 background PiP still experimental. Next 16E-3: live caption style and stale pixels.

## Sources
https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller/stoppictureinpicture%28%29
https://developer.apple.com/documentation/avkit/avpictureinpicturecontrollerdelegate/
https://developer.apple.com/documentation/avkit/avpictureinpicturecontroller
