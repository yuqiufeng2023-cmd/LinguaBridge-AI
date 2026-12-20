# LinguaBridge AI v0.9.11 Build 110 — Stage 9A

Baseline: Stage 8Z. No changes to build/version, iOS 18 deployment target, provider configuration, permissions, native player or signing.

## Reference research
AFM Screen Translator public README and iOS limitations documentation describe recently emitted output fingerprints and target-language filtering: https://github.com/Chedrian07/afm-screen-translator and https://github.com/Chedrian07/afm-screen-translator/blob/main/docs/IOS-LIMITS.md . This stage independently implements conservative whole-caption matching; no third-party code or dependency is copied. Target-language-only filtering is not implemented because mixed-language, proper names and numerals may be legitimate source input.

## Production modifications
- `PositionedTranslation.swift`: `RegionOverlayFingerprint` builds an exact canonical string comparison key (not a hash), using the existing bounded normalization and removing OCR-inserted whitespace between Han/kana glyphs. Latin and Korean word boundaries and punctuation are preserved. Precompute full and truncated render keys, including both ellipsis forms and missing ellipsis. No substring or fuzzy matching. At most four comparison keys per accepted output, at most eight recent outputs; source/translation caches otherwise unchanged.
- `RegionCaptionRelay` associates feedback keys with accepted-frame monotonic uptime, expires matches after 15 seconds, and purges expired records on a new acceptance. Duplicate frame polling does not extend the expiry. Clear retains recent feedback, full reset discards it, and existing generation isolation remains. Nonfinite/backwards time does not bypass retained feedback. The 15-second choice is a conservative host-overlay grace interval, NOT a translation session limit. Keys are retained only in host memory; an expired key may remain allocated until next acceptance or reset, bounded by the eight-entry cap.
- `RegionCaptureView.swift`: apply the same clock-scoped feedback check before feeding stable OCR, refreshing captions, starting a translation request, and consuming its response. No new cloud permission or API behavior. The capture extension's marker check and native PiP restrictions are unchanged.
- Updated Stage 8C and 8H test calls to supply their existing simulated monotonic clocks, preserving all prior assertions. Added Stage 9A tests and appended to portable regression runner.

## Limitations
Comparison keys deliberately collapse whitespace between selected Han/kana scalars; legitimate matching inputs may be suppressed temporarily. Exact whole-caption matching cannot identify partial crops, mixed overlay/source text, incorrect characters, or arbitrary OCR errors. Feedback records correspond to accepted outputs, not proof of actual display; after expiry or capacity eviction an old visible caption may no longer be recognized. This host-only policy does not enable continuous real OCR plus native PiP, arbitrary echo prevention, background host translation, cross-process output fingerprint sharing, or network checkpoint recovery. No new fixed total duration for live translation. Actual OCR, SwiftUI/ReplayKit/PiP behavior, memory, energy, and iOS 18–27 compatibility need native SDK and device verification.

No Xcode build, signing, iPhone test, GitHub push, or actual API calls. Only targeted portable regression and syntax checks; full historic suite not rerun.

## Verification results
- Stage 9A: 20,000 simulated updates and 1,000 duplicate polls, Chinese/Japanese reflow, full/clipped keys, exact boundaries, expiration, reset and generation isolation passed.
- Stage 8C (172,800 caption updates), 8D (freshness and replay), 8H (86,400 updates and bounded feedback), 8Z (172,800 normal and 10,000 slow capture callbacks) targeted portable regressions passed. Stages 8C/8D/8H compiled with `-O`; 9A/8Z used default optimization. All 25 production Swift files parsed; all six shell scripts parsed; project and five plist/entitlement/privacy files passed `plutil -lint`. These results do not imply Apple SDK type-checking or native device performance.
- Baseline file comparison: 234 baseline files retained, 3 added, 6 changed (2 production Swift files, 2 historical smoke test call sites, README and smoke runner). No deleted files.
