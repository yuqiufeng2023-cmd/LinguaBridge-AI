# Build110 Stage16E-7F — opt-in background capture/translation experiment

Baseline Stage16E7E ZIP: all 893 listed hashes verified. No GitHub push, actual iOS build, native SDK typecheck, real provider requests or iOS device execution.

## Implementation
- Reuse the iOS 27 full-display ScreenCaptureKit path and existing OCR, Apple installed language packages, HTTPS cloud authorization and latest-only translation gate. Add an alternate host plist declaring the Apple-documented `screen-capture` background mode and a private experiment marker. Default host Info.plist and ReplayKit extension plist are unchanged. Only the host target uses the overridable plist and additional compiler-condition settings. Both the explicit `LINGUABRIDGE_SCK_PROBE` compiler condition and the alternate plist are needed for the background experiment. Not enabled by default. No audio recording, silent audio or `beginBackgroundTask` used as a keepalive.
- User separately opts into background continuous work for each session (default off/reset after completion). Cloud dialog freezes and displays background consent; verify selection and existing current provider, model, key, language and term preferences before starting and during each paid request. Offline continuous checks current Apple engine and pair. Diagnostic and one-shot Apple paths remain foreground-only. Entering background with no authorization, missing capability, no healthy frame, invalid protected-data state or a non-running stream stops the session. Inactive state does not authorize requests. No attempt replay; cancellation does not free running work early. Confirmed and fresh cues only; previous four-second OCR validity, ten-second publication deadline and one-second cloud admission interval remain.
- Model-owned 250 ms poll for continuous sessions, independent of the SwiftUI view task. Frame heartbeat tracks monotonic arrival times; no first frame or a >15 s gap denies background authorization, and a resumed frame after the gap does not revive consent. System stop/selection changes and explicit page dismissal continue revoking authorization and draining workers. Protected-data checks plus protected-data-will-become-unavailable notification are conservative safeguards, not proof of instant lock detection. If suspended, checks run only when the OS permits execution. A static scene with no callbacks can stop the experiment after the gap; not an overall duration limit. Foreground-only and ordinary ReplayKit paths are retained. Background publication means in-memory translated text only: no new PiP or overlay delivery in this stage.
- Two production Swift files modified: RegionNativeCaptureProbe.swift and RegionCaptureView.swift. Host project setting and opt-in plist added; no external dependencies. Historical five E7 smoke scripts' static background-stop check updated to require default-deny path rather than hardcoded unconditional stop. Unified test plan now 173 groups, 8 shards.

## Native build instructions — not executed
Use actual Xcode 27 or later. First run `bash Tests/check-stage16e7-native-sdk.sh`; then a separate explicit experimental build (unsigned, not installable until appropriately signed):

```sh
xcodebuild -project LinguaBridge.xcodeproj -scheme LinguaBridge -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath /tmp/LinguaBridgeSCKExperimental \
  CODE_SIGNING_ALLOWED=NO \
  LINGUABRIDGE_HOST_INFOPLIST=LinguaBridge/Info-SCK-Experimental.plist \
  LINGUABRIDGE_EXPERIMENTAL_SWIFT_CONDITIONS=LINGUABRIDGE_SCK_PROBE build
```

Inspect the resulting **host** Info.plist for screen-capture and the experiment marker; the extension must retain its own original Info.plist. Ordinary builds must omit these overrides. No macOS toolchain in this environment, so this command's real Xcode setting expansion, SDK availability, code signing and capture permissions remain unverified.

## Verification performed
- New production portable policy/live gate suite: 8,405 assertions, Swift 5 strict concurrency complete/warnings-as-errors; 27 source/plist integration checks. Covers 128 authorization combinations, lifecycle gaps, no revival, request revocation, no replay, and current-caption publication. No iOS runtime behavior tested.
- Re-ran continuous offline 2,416 assertions and cloud 1,776 assertions (mocked network only); 13 + 20 integration checks passed. Both used modified production portable gate. The earlier capture/OCR/single-shot suites were not rerun this turn.
- 22 dependency, 9 SDK-script fixture, 4 unified plan/native target configuration and 20 bundle checks = 55 distinct confirmed policy tests. Full runner test invocation timed out; four relevant plan tests rerun separately passed. Full 67-policy and 173-group regression not claimed. All 26 production Swift source files syntax parsed (not native typechecked).
- Native ScreenCaptureKit compile and real device execution unavailable: xcrun missing. Actual frame metadata, background duration, device lock behavior, Apple language packages, network cancellation, battery/thermal behavior, protected-content handling, capture startup/stop and system privacy controls require real validation. The app cannot guarantee background execution. No new PiP yet; E-01/A-05 remain open.

## Implementation references
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
- https://developer.apple.com/documentation/ScreenCaptureKit
- Existing RegionNativeLiveGate, RegionNativeOCRPolicy, RegionDynamicCloudAuthorization, AppleTranslationCallGate.

Next: Stage16E-7G integrate current native-caption publication with existing PiP ownership/rendering and anti-feedback guards. Keep all experimental flags off until the complete native audit and real device tests.
