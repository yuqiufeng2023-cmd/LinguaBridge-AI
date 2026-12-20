# Build 110 Stage 11O source review

Baseline: Stage 11N full archive; all 470 SHA-256 manifest entries verified before edits. Production changes confined to RegionCaptureChannel.swift and BroadcastOCR/SampleHandler.swift.

## Implementation
- Dynamic PiP experimental mode only: resolve the original language and selected Chinese script from Vision's supported languages. Prefer a fast bilingual request if both languages are supported; otherwise choose an accurate bilingual request if both are supported there. Preserve the existing single-language fallback if no bilingual plan is available. If probing is inconclusive, retain the original fallback behavior. Other OCR modes keep their original selection logic. Source is first in the recognition language list, the selected Chinese script second; no opposite-script substitution or second OCR request. Capability probing occurs once per level at broadcast startup. Accurate requests retain the existing 1-second minimum start interval and 0.25-second post-work cooldown.
- Fix a truncation edge case where a Latin prefix could push every CJK character beyond the retained 119 characters: reject the resulting Latin-only caption rather than allowing it into the dynamic cache. The existing 120-character cap remains; no changes to page timing, translation requests, leases, or authorization.
- CJK-containing mixed source/overlay frames remain conservatively rejected. No fuzzy matching or substring suppression. Fully Latin partial crops may still evade detection. Vision may support individual languages without behaving reliably in combination; combined-request failures follow the existing unavailable-state path. Real accuracy, latency and power impact are unverified.

## References
- https://developer.apple.com/documentation/vision/recognizing-text-in-images
- https://github.com/Fan-chou/mac-ocr-http
- https://github.com/mashi727/macos-vision-ocr
Independent implementation; no third-party code or dependencies copied.

## Verification
See build110-stage11o-test.log. Linux Swift portable policy tests and production syntax parsing do not establish iOS SDK compilation, Vision language compatibility, ReplayKit/PiP behavior or real translation quality. No Xcode build, API call, device test or GitHub upload.
