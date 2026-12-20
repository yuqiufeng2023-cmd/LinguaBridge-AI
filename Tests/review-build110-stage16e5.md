# Build110 Stage16E-5 — scene capture compatibility

Baseline: Stage16E4 archive; all 782 baseline SHA-256 entries checked before editing.

## Production changes
- RegionCaptureChannel: portable scene evidence policy denies empty, unknown or captured states.
- RegionCaptureView: six deprecated UIScreen.main.isCaptured reads replaced with fresh UIWindowScene.traitCollection.sceneCaptureState checks across connected app scenes. Unknown/future enum state denies independent capture. Preparation and orphan cleanup require active foreground; ordinary preview callbacks read traits at invocation, not a stored SwiftUI boolean. Existing authorized concurrent probe uses its own config/session authorization, unchanged.
- RegionCaptureView and RegionPiPPreview: three deprecated notification subscriptions replaced by SwiftUI isSceneCaptured change callbacks. Existing periodic polling remains. New capture instructions explicitly say detection is app-scoped, not proof no other app is capturing. Foreground-only PiP labels clarified. iOS 27 note states ScreenCaptureKit not implemented; ReplayKit picker and extension retained, microphone disabled.
- No new third-party dependencies or changes to deployment target. No background keepalive technique added.

## Verified in this container
- 1093 assertions compiling production API.swift and RegionCaptureChannel.swift (all 0–6 scene evidence combinations); 13 textual integration checks. Native UIKit adapter not exercised.
- Stage16E4 1820 + 40 extracted-predicate assertions and 18 textual checks passed. Stage16E3 12000 assertions and 10 textual checks passed.
- 25 production Swift files parsed; Python SDK preflight 9, dependency 16 and release bundle 20 test cases passed (fixtures/static; no Xcode SDK here).

## Migration and remaining gates
Apple documents ScreenCaptureKit for iOS 27 full-display or in-app capture through system picker, replacing ReplayKit streaming/mirroring. A-05 remains open: implement separate availability-gated native adapter only after verifying iOS 27 SDK types, permissions, actual full-display frame delivery across apps, scene lifecycle, audio disabled, crop orientation, bounded OCR worker, explicit stop and cancellation, and PiP authorization. Maintain ReplayKit for older systems until tested. No silent audio or automatic cloud fallback. Scene capture traits only describe app scenes; multiple windows, external displays, background state (including unspecified), own broadcast alongside PiP, and OS-level capture changes require real hardware tests. Conservative unknown state may block standalone demo or cleanup until foreground scene state is known. Main App suspension and true cross-app continuous translation remain unproven. No signed or unsigned Xcode build, native API typecheck, real broadcast, or GitHub upload in this stage. Full historical regression not rerun.

## References
- https://developer.apple.com/documentation/swiftui/protecting-sensitive-content-when-screen-sharing
- https://developer.apple.com/documentation/uikit/uitraitcollection/scenecapturestate
- https://developer.apple.com/documentation/uikit/uiscenecapturestate
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
- https://developer.apple.com/documentation/replaykit/rpsystembroadcastpickerview
