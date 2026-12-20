# Stage 16G-1 — Apple text and comparison integration
Baseline: Stage16F4. Verified all 820 entries in the baseline manifest before modifications.

## Changes
- Main text page: persistent explicit Apple offline switch, existing cloud choice remains default. Existing manual/automatic translation and clear/copy/read/history paths reused; source must be explicit or confidently detected, different from target, and <=64,000 UTF-8 bytes. Missing/unsupported pack is handled by the existing Apple bridge; no third-party fallback. Cloud style and streaming controls are disabled while Apple is selected, and automatic submission messaging changes. Independent offline page remains for pack management. Engine is captured in request context so a switch invalidates delayed automatic submission and old results. Completed results retain actual engine label even when the selection changes. Compare adoption has a separate label.
- Compare: one Apple slot among 2–3 models, explicit toggle per slot; existing default cloud selection unchanged. Apple excluded from cloud job list, uses its own visible worker; existing cloud choices still send to their selected providers. Display missing provider/model/authentication and input errors rather than silently disabling. Use availableKey for request startup. Cancellation invalidates identity, cancels Apple bridge and retains busy state until the task group drains within the view. No new dependencies. This does not redesign app-wide cloud cancellation or concurrent requests across different views.
- Existing Apple bridge checks installed packs before and immediately before translation; SwiftUI translationTask can request downloads if a pack disappears in a race, per Apple docs. No claim that all Apple network/metrics are disabled or that installed packs always exist. No actual provider calls or native Apple translation performed here.
- Stage16G next: interpreter/continuous speech and other entry points. ScreenCaptureKit native completion remains deferred by user request.

## Verification
- Stage16G1: 515 portable production policy assertions, 17 static UI integration checks. Stage14E: 4,288 combinations / 8,577 assertions and 11 wiring checks. Apple feature bridge mock worker regression passed (pack gate, cancellation, timeout, late result rejection). All 26 production Swift files parsed. 55 Python build-policy and runner tests passed (16+9+10+20). No native SwiftUI typecheck, Xcode build, true language pack install/translation, or device testing. Initial Python unittest discovery found zero because scripts have hyphenated filenames; ran each script directly instead and all passed.

## Reference
- https://developer.apple.com/documentation/translation/translationsession
- https://developer.apple.com/documentation/translation/translationsession/canrequestdownloads
- https://developer.apple.com/documentation/translation/languageavailability
