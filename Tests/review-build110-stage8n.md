# Build 110 Stage 8N — native PiP asynchronous lifecycle hardening

Baseline: Stage 8M complete source archive. Build/marketing version unchanged. No new entitlements, native background OCR, audio capture, or translation provider. No video playback duration restriction added.

## Findings and changes
- Native PiP start callbacks previously did not independently verify the 8-second startup deadline. Use shared portable policy for request and completion; reject missing/nonfinite deadline, rollback, timeout, lost capture permission, and background completion. Synthetic startup callbacks during temporary inactive (but not background) state remain possible; real captions still require active foreground authorization.
- On actual background entry, revoke a pending start or prepared-only renderer; preserve only synthetic PiP already confirmed by the delegate and native controller. Observe both scene phase and application background notification. This conservative policy may require a retry if iOS delivers background before the start callback.
- Clear controller ownership before requesting stop; retain the weak delegate for a pending start so a late callback can request stop again while the model remains alive. Do not claim that iOS will synchronously stop or clear the native floating window.
- Install probe cleanup ownership before checking PiP support, so unsupported devices immediately release their matching diagnostic config. Background and disappearance also attempt matching-config cleanup; a newer session is not removed. Screen-capture changes now trigger the existing validation immediately, in addition to the polling loop.
- Real caption handoff remains foreground-only and limited by its existing 20-second authorization; synthetic diagnostics do not do OCR or translation. The 8-second startup timeout is not a video playback duration limit.

## Verification
Swift 6.2.1 Linux, Swift 5 source mode: new Stage 8N portable test passed (64 request combinations, 16 callback combinations, deadline boundaries, invalid clock values and four background policies). Stage 8B, 8E, 8J, 8K, 8L and 8M tests passed in separate commands. All 25 production Swift files parsed; first parse command used incorrect CLI flag order, corrected and rerun successfully. Shell syntax passed. No full smoke suite rerun in this stage. See `build110-stage8n-test.log`.

## Native validation still required
Apple SDK typecheck, Xcode build, signing and real iPhone validation are not performed. Verify delayed/duplicate native delegate callbacks, inactive-to-active transition, home/lock during startup, confirmed synthetic PiP background operation, screen capture change, unsupported device cleanup, audio restoration and actual window removal. PiP/ReplayKit system scheduling and late callbacks after model deallocation are not guaranteed by portable tests. Native concurrent real OCR and PiP remain disabled; no background translation claim. No GitHub writes.
