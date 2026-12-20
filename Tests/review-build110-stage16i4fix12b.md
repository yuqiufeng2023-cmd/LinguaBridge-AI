# LinguaBridge AI v0.9.11 Build 110 — Stage 16I-4 Fix 12B

Baseline: Fix 12A. Scope: original tracker B-19 (numeric clamping) and E-15 (OCR language), plus adjacent UI/speech settings. Original 135-entry tracker retained byte-for-byte; neither broad item is closed pending native verification and further review.

## Changes

- `PositionedTranslation.swift`: `SafeNumericPreference` validates nonfinite persisted input before clamping. `ImageOCRLanguagePolicy` returns only advertised identifiers, maintains priority and deduplicates normalized tags; prefers a generic language before a regional variant; preserves Chinese script distinctions in explicit matching, omitting the Simplified default when only Traditional is requested. `OCRNormalizedBox` validates finite, bounded geometry and clips intersecting edge boxes before computing row indices. Invalid geometry is rejected rather than converted to Int.
- `Speech.swift`: both ImageOCR recognition entry points use capability discovery and fail explicitly if discovery fails or no suitable supported candidate exists; no hardcoded presumed English support. Existing automatic language detection and Chinese/Italian/English mixed preferences retained, so this is not a forced single-language mode. Positioned OCR validates geometry before sorting and assigning sequential IDs. System TTS rate/pitch bounded before Float conversion.
- `Settings.swift`: bounded bindings on read/write for font size, speech rate/pitch and segment silence; safe display conversion. `ScreenshotTools.swift`: bounded bindings for four crop controls and four subtitle style controls; validated style used for labels and rendering. `LinguaBridgeApp.swift`: interpreter font and segmentation interval use safe values.
- `.github/workflows/build-ios.yml`: new targeted regression in final CI shard. No added dependency or feature removal.

## References consulted

- Apple Vision: https://developer.apple.com/documentation/vision/vnrecognizetextrequest/recognitionlanguages?changes=_6 (ordered language identifiers)
- Apple Vision: https://developer.apple.com/documentation/vision/vnrecognizetextrequest/supportedrecognitionlanguages%28%29?language=_6 (supported capability query)
- Apple Swift: https://developer.apple.com/documentation/swift/floatingpoint (nonfinite values); https://developer.apple.com/documentation/swift/int/init%28exactly%3A%29-7qdwf?changes=_10_1 (representable conversion).
- Reused the project's existing region OCR language matching approach; independently implemented bounded helpers.

## Actual executed verification

- `Tests/run-stage16i4fix12b-smoke.sh`: exit 0; 2,042 portable assertions (including 1,000 box iterations) and 13 source integration checks. Swift 5 mode, strict-concurrency complete, warnings as errors for compiled portable files.
- 4 historical groups exit 0: 16F2 (123 assertions + 14 integration checks), Fix9 (3,521 + 12), Fix11E (20,000 + 12), Fix12A (18 + 10). These are targeted groups, not full post-fix regression.
- All 26 production Swift files parsed with `swiftc -frontend -parse`, exit 0. No iOS SDK type-check performed.
- Original Fix12A file comparison: zero missing files, precisely five intended production files + README and workflow changed. Original audit tracker byte-identical. Logs: `Tests/stage16i4fix12b-evidence/`.

## Limits and next step

Malformed coordinate and persisted value cases exercised through production portable helpers; native Vision observation injection and SwiftUI rendering not tested. No claim that Vision automatic detection will never choose another script; real multilingual accuracy, system capability errors and native UI must be tested on iPhone. The wider B-19 numeric audit and E-15 OCR language issue remain open, particularly AVPlayer/Speech hardware metadata and broadcast paths. No full 176-group run, real API, Xcode build, IPA or GitHub upload in this stage. Next: Fix 12C continue reviewing numeric/time-axis and audio edge cases against the original tracker, then run broader regression.
