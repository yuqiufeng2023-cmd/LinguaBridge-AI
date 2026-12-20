# Build 110 · Stage 8W

Base: exact Stage 8V archive (222 files). No build number, deployment target, permissions or player decoder changes.

## Changes
- Global feature engine resolution refuses a stale same-ID Provider value instead of sending a request using mismatched settings.
- `RegionCloudConfiguration` validates and freezes provider, credential, scene and glossary in memory. Description/debugDescription redact the configuration. No new persistence or logging of credentials; the existing custom prompt behavior is unchanged.
- Broadcast OCR confirmation captures the configuration before consent and checks it again at activation. The cloud request uses the frozen configuration; credential/preferences are checked before dispatch and after response. Provider and preferences are checked during polling; credential changes are checked at confirmation/request boundaries, not continuously on cache hits. Cached results remain from the authorized configuration.
- Foreground video-region OCR now uses the same immutable cloud configuration, rejects configuration changes at worker/request boundaries and rejects superseded requests before transport. No automatic provider fallback or replay added.
- Both regional translation paths keep canceled task handles until worker defer exits. Video OCR also retains its scan-task handle; start/open controls are disabled during drain. Existing generation fences remain. This is per-view Swift worker exit protection, not proof of native service or remote server cancellation, or app-wide/cross-process mutual exclusion.

## Validation
Five focused Linux suites: API, Stage 6 engine resolution, new Stage 8W configuration tests, Stage 8C relay regression, SSE fixture transport. All passed. 25 production Swift files parsed and 6 shell scripts checked. See build110-stage8w-test.log. New smoke test included in run-linux-smoke.sh for subsequent full runs. No actual provider requests were sent; the tests use portable logic and fixtures, not a real iPhone. The complete historical suite was not rerun.

## Remaining limitations
- Native SwiftUI lifecycle, Keychain access, Apple translation/Vision/AVFoundation and OS/network task teardown still need Xcode type-check/build and device verification. If a native call fails to return after cancellation, restart is blocked in the affected view until the worker exits. Leaving and recreating a view is not a process-wide drain guarantee.
- A request canceled after dispatch may still be processed or billed remotely. No new network replay or automatic recovery policy; other provider and live-media consent paths have not been comprehensively audited this stage.
- No continuous background cross-app OCR/PiP translation implemented. No new time limit on live playback. No GitHub upload or official Xcode build.

## Next
Review cross-view/process ownership for capture, audio and OCR; native cancellation and network-resume checkpoints; consent binding for remaining media paths; long-running device memory and background cleanup.
