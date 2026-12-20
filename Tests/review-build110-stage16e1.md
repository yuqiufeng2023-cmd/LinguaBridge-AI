# Build110 Stage16E-1 — broadcast authorization and mailbox privacy

Baseline Stage16D7, all 763 listed SHA-256 entries verified before edits. No dependency, feature removal, GitHub upload, real vendor requests or Xcode build.

## Production changes
- RegionCaptureChannel: producer-side video inactivity lease, monotonic uptime and nondecreasing wall clock, terminal failure on >120 s inactivity or invalid/regressed clock. Actual unpaused video callbacks (including throttled callbacks) renew; paused callbacks, validation, OCR completion and host polling do not. Keep existing 120 s start window, 4 s reader freshness, 12 s host watchdog and per-generation atomic mailbox. No fixed total duration; original 24 h viewing regression preserved. Expiry is enforced on the next callback, not a background timer.
- iOS configuration, latest snapshot and digest lease use atomic complete file protection. Transient per-session folder requests backup exclusion before publishing configuration; failure rolls back preparation. No keys, screen pixels or audio added to IPC. Linux uses atomic writes only. Real protection-class and backup-exclusion behavior must be checked on iOS; this is OS data protection, not application-level encryption.
- SampleHandler initializes and checks lease; abnormal finish attempts an empty terminal snapshot without recursive error handling or deleting another generation. Revocation/atomic-write failure or clock rollback may prevent terminal write; prior freshness guard remains. If the OS kills or suspends the extension without a callback, no guarantee of immediate disk cleanup or termination; host cleanup still required. Capture UI describes idle limit and lock-screen restriction.

## Verification
- Direct production RegionCaptureChannel: 86,423 assertions, including 86,400 sequential video renewals and idle expiry, terminal irreversibility, clock rollback and invalid values, real temporary mailbox operations.
- Exact SampleHandler with simulated ReplayKit/Vision: 15 assertions, late video and long pause/resume; no OCR after expiry, empty terminal snapshot. No actual OCR, native callback or iOS file protection test.
- Stage8J (24h active), Stage9W (20,000 simulated transitions), Stage9V (20,000 fixture transitions), Stage11Z handler replay (4 modes) passed. 55 Python build-policy tests passed. All 25 production Swift files parsed; iOS-only paths not typechecked by Linux. Full historical regressions and Stage16D7 full-controller timeout retest not run here.

## References
- https://developer.apple.com/documentation/uikit/encrypting-your-app-s-files
- https://developer.apple.com/documentation/foundation/nsdata/writingoptions/completefileprotection
- https://developer.apple.com/documentation/replaykit/rpbroadcastsamplehandler

## Remaining
E-02 partial: real lock/unlock, crash residue, backup exclusion, OS suspension, and system broadcast indicator need device validation. B-16 cross-process races and B-01/E-12 PiP teardown remain open; E-01 background PiP still experimental. Next Stage16E-2: PiP lifecycle and worker ownership, then style/engine consistency and screen capture compatibility.
