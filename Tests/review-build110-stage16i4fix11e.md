# LinguaBridge AI v0.9.11 Build 110 — Stage16I4Fix11E

## Scope
Fix11D is the baseline. Its 1718 manifest entries passed before editing. The original 135-item tracker is unchanged. The production changes are limited to PositionedTranslation.swift and RegionLiveVideo.swift. No new dependency and no GitHub upload.

## Findings and changes
- Source inspection: video OCR freshness previously checked playback time/status/rate and an epoch but did not check the current player's item identity or readiness. A failed or replaced item could leave the old caption eligible until the next scan/watchdog. Bind the scan to its original item, reject a failed or replaced item, and require readyToPlay before accepting new frames, using cached subtitles or displaying the OCR preview. Keep existing seek epoch, two-frame confirmation and exact-pixel skip safeguards. Native behavior has not been reproduced or verified on iOS.
- Source inspection: cached video captions previously checked provider and preferences but not actual credential availability. KeyStore.get also conflated inaccessible credentials and an empty key (important for key-optional local endpoints). Use availableKey (nil fails closed, empty is distinct), revalidate provider/key/preferences before scanning, submitting translation and displaying cached captions/preview. Existing per-part cloud authorization remains in place. The read-only display path now also checks credential availability, which may have a performance cost and needs native measurement.
- Adopt the existing dynamic region translation policy of at least one second between new video cloud cue admissions (inspired by Resilience4j admission limiting). No queue of superseded cues, no automatic repeat of paid requests. A rejected admission leaves no outstanding work; failed, cancelled or superseded cues do not refund the interval. Same-session blank/seek invalidation does not reset the interval. Cache hits and Apple local translation are not delayed by the limiter. This is a conservative product policy, not an API provider limit or a monetary cap; very brief subtitles may be missed, and a single translation may send several chunks/retries via existing transport. New scan sessions start a new budget. Existing exact-match cache, capacity, frame freshness lease and optional exact-pixel one-skip policy remain intact.

## References (design only; independent Swift implementation)
- Android Media3 Player state/readiness and position discontinuities: https://developer.android.com/reference/androidx/media3/common/Player
- Resilience4j RateLimiter: https://resilience4j.readme.io/docs/ratelimiter

## Actual Linux verification
- Focused production subtitle-gate tests: 20,000 assertions over 1,000 cycles, exit 0. Swift 5 strict concurrency complete, warnings as errors. 12 source integration checks, exit 0. These check native wiring, not native runtime. Logs under Tests/stage16i4fix11e-evidence/.
- Four historical targeted smoke groups exit 0: Stage11D, Stage11I, Stage9P, Stage9Q. Includes cache reuse, strict stale response rejection, identical-frame skip, pause/seek/duplicate/clock regression.
- All 26 production Swift frontend syntax checks exit 0. New CI step added. Full 176 post-fix regression, native Xcode typecheck/compile, live API, real AVPlayer/Keychain and device performance tests remain pending.
- No quantitative API-cost, thermal or latency savings claimed. No change to frame matching tolerance or actual OCR recognition accuracy. No claim of complete Fix11 audit or all 135 original findings resolved.
