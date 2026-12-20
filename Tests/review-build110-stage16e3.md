# Build110 Stage16E-3 — Caption style refresh and freshness

Baseline: Stage16E2 review archive; prior SHA-256 manifest checked before editing.

## Production changes
- `RegionPiPPreview.swift`: style comparison happens before playback/readiness guard; effective visual changes invalidate raster caches and flush queued/displayed pixels; both style controls trigger a tick upon normalized preference change. Render-size changes also flush old images when effective maximum changes. No playback restart, new translation, permission or lease extension. Paused image may be blank until resume. Memory-warning behavior remains cache-only. The existing iOS display-layer API is retained for consistency with the renderer; Apple marks it discouraged since iOS 17 and recommends `sampleBufferRenderer`. A broader asynchronous renderer migration needs separate native lifecycle validation.
- `RegionCaptureChannel.swift`: tested style replacement retains semantic preference even if current pixels are identical (automatic vs manual).
- `RegionCaptureView.swift`: frontend display uses existing `RegionLivePiPPolicy.display`, requiring exact published text, identity, authorization and both time bounds; it does not extend the caption lease. Existing source/cue/feedback checks remain. No attempt to claim all stale-result issues across all pages fixed. Video overlay size and opacity remain independent of PiP canvas size/theme.
- CI includes the new test runner. No dependency or functionality removal.

## Executed tests
- New Stage16E3: 12,000 assertions over 2,400 style transitions using production style and raster-cache types; 10 source integration checks (not UIKit runtime).
- Stage11L: 20,000 preference/geometry/cache-policy cases, 20 defaults combinations, invalid defaults and four contrast pairs passed.
- Stage9D: 10,000 media ownership cycles, 20,000 caption authorization/freshness cases passed.
- Stage16E2: 13,617 retirement/ownership assertions and 10 wiring checks passed.
- Three build-policy Python suites passed. All 25 production Swift files parsed.

## References
https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/flushandremoveimage%28%29
https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/isreadyformoremediadata

## Remaining
Native Xcode build, actual PiP pause/flush behavior, refresh latency, all UI variants, full historical regression, true device tests not run. Native retirement missing callback remains open. E04 and E10 partially addressed; stage16E4 next for engine/language linkage. No GitHub upload.
