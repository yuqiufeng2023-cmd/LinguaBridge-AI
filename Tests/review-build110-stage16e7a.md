# Build110 Stage16E-7A — native screen-capture migration spike

Baseline: Stage16E6 ZIP; all 790 manifest entries validated before changes. No change to ReplayKit handler, caption rendering or translation providers.

## Production code (opt-in only)
- `RegionNativeCaptureProbe.swift` is in the host app target only. The portable lifecycle is compiled normally; the native branch and its UI require `LINGUABRIDGE_SCK_PROBE`, ScreenCaptureKit and iOS 27 at runtime. Explicit opt-in with missing module fails compilation. No default project flags changed. `RegionCaptureView` opens a dedicated sheet only when the legacy configuration is absent, scene status permits, and no existing translation/PiP is active. Rechecks these conditions before acquisition of MediaWorkerGate ownership.
- Native candidate uses the system content-sharing picker, one display selection, one SCStream, screen output only, requested 720x720/2 fps/3 queue slots; microphone and audio capture disabled. It counts valid screen buffer deliveries only, up to 1 million. No image pixel read, OCR, file storage, audio output, network or translation. These configuration values are requests, not measured output geometry or frame rate.
- Observer and stream identities guard stale callbacks. Cancel during start drains the start operation before stopping. Terminal callback while stopping waits for the pending stop to return. Stop error without terminal confirmation quarantines the session; resource lease remains held until confirmed. Picker cancellation restores prior picker settings. Background transition requests stop, no silent audio keepalive. Picker timeout 120 seconds; hung native start/stop may still require system stop or restart.

## Checks actually run
- 3600 portable lifecycle assertions (100 deterministic cycles), 12 textual integration checks. Native branch not executed by those tests.
- Prior E5: 1093 assertions and 13 integration checks; the prior exact call-site count was relaxed to >=6 to allow added guarded entry points. E6: 6897 assertions and 10 integration checks.
- Build policy fixture tests: SDK 9, dependency 16, release 20. Syntax parse of all 26 Swift production files (Linux swiftc; inactive native branch not typechecked).
- `Tests/check-stage16e7-native-sdk.sh` attempted; blocked at `xcrun: command not found`. No native compile result, Xcode build, simulator, device, CI or provider calls. No GitHub upload.

## Migration next steps / acceptance gates
1. Run explicit SDK typecheck for device and simulator with Xcode 27; fix actual API or availability diagnostics. Then build a separate opt-in host app and validate picker, consent, stop, rotation, stale callbacks, permissions and interruption. Default builds still use ReplayKit.
2. Implement bounded native OCR worker from existing RegionBroadcastRasterBudget/RegionCaptureGeometry and language selection, but validate SCStreamFrameInfo orientation/content geometry instead of assuming ReplayKit attachments. Reject ambiguous frame geometry. Reuse existing cue authorization and feedback protection, not raw screenshots in files. Native producer and ReplayKit producer must be mutually exclusive.
3. Only for proven full-display capture, add `screen-capture` background mode in appropriate iOS27 build configuration; use explicit system permission and immediate stop. Test native app suspension, PiP concurrent rendering, capture feedback, protected content, locked screen, cloud opt-in and offline language packs. Do not claim this is verified by adding a plist value alone. Keep iOS18–26 legacy path and no automatic fallback after rejected consent.
4. Release only after real hardware tests and SDK compilation. No audio-video feature removed, no additional third-party dependency. A-05/E-01 remain open.

## Official sources
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
- https://developer.apple.com/documentation/screencapturekit/sccontentsharingpicker
- https://developer.apple.com/documentation/screencapturekit/sccontentsharingpickerobserver
- https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration
- https://developer.apple.com/documentation/bundleresources/information-property-list/uibackgroundmodes
