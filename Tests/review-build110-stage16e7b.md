# Build110 Stage16E-7B — bounded native OCR diagnostic

Baseline: Stage16E7A archive; all 796 entries in its manifest verified before edits. Experimental native path stays behind `LINGUABRIDGE_SCK_PROBE` and iOS 27 availability. Legacy ReplayKit behavior unchanged.

## Production changes
- `RegionNativeCaptureProbe.swift` adds an optional local region OCR diagnostic, off by default even in the experimental sheet. Separate affirmative toggle before system picker. Freeze crop, orientation and source language for one session. OCR admitted only after successful start; no audio, cloud requests, history, file or raw text UI. In-memory candidate text is used only for the existing two-observation stability policy and cleared on revocation. No translated cue is published.
- Uses `RegionBroadcastRasterBudget`, `RegionCaptureGeometry`, `RegionOCRLanguagePlan`, `RegionOCRTextCollector`, `RegionFrameStability`; requires `.complete` metadata, explicit ImageIO orientation attachment, unambiguous full-raster contentRect, finite/monotonic timing, valid selected orientation, raster caps. Synchronous serial sample handler, max one job, minimum 0.75 seconds between starts, no additional app frame queue, resize crop to <=1280 longest side. Reject unknown/unsupported language rather than silently choose another. Results older than four seconds from callback admission are discarded; this is not a measurement of capture-to-display latency. Two-frame stability expires four seconds after latest matching admission. No feedback text displayed.
- Important deliberately conservative boundary: no assumption that SCK `videoOrientation` numeric values are EXIF. The actual iOS 27 buffer attachment and contentRect unit/letterbox semantics have not been verified. A normal captured frame may fail the gate; requested dimensions (1280x720 or inverse) do not guarantee actual geometry. Native frame diagnostics expose completed/rejected counts only. Device metadata validation is required before accepting additional mappings.
- System selection change immediately revokes the callback. Stop retains media lease until system termination plus serial output queue drain. No premature release if native OCR hangs. No forced restart. Does not add background mode or relax capture consent.
- SDK probe now includes shared portable dependencies; separate new portable smoke runner added to existing manual GitHub workflow (not run remotely).

## Checks actually run
- 3229 new portable assertions: authorized start, throttling, one job, ticket identity, geometry/orientation and byte bounds, matching cues, expiration, duplicate PTS, invalid clock and revoke/drain. 16 textual integration checks. Native SDK code is not executed in these tests.
- E7A 3600 + 12 wiring, E6 6897 + 10 wiring, E5 1093 + 13 wiring all freshly passed. E7A check updated to reflect opt-in OCR and shared dependencies.
- 9 SDK, 16 dependency, 20 release fixture tests passed (45 total). All production Swift files parsed using Linux Swift; inactive native branch not typechecked. SDK probe attempted and blocked by missing `xcrun`.
- No Xcode build, simulator, native frame, actual OCR or real provider call. No GitHub upload.

## Remaining / next
Validate actual iOS 27 SDK and frame orientation/rect units, rotation and stop/drain on device; native path may reject all frames until metadata mapping is validated. Only then connect a scoped, expiring cue to translation and PiP with explicit cloud consent, feedback protection and real background capture permission. A-05/E-01 remain open. No default-path functional removal or new third-party dependencies. Do not claim native background translation is implemented.

## References
- https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-on-ios
- https://developer.apple.com/documentation/screencapturekit/scstreamframeinfo
- https://developer.apple.com/documentation/vision/detecting-objects-in-still-images
- https://developer.apple.com/videos/play/wwdc2022/10155/
