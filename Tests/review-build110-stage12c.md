# Stage 12C — PiP pixel eviction and page measurement reuse

Base: Stage 12B archive, all 572 entries of its SHA-256 manifest verified. Version remains 0.9.11 (110). No dependencies, permissions, native player or API changes.

## Production changes
- `RegionPiPPreview.swift`: memory warning evicts recreatable rasters via `invalidateCaptionPixels` instead of clearing selected cue identities. Dynamic page plan and dwell clock stay intact for an unchanged authorized cue. Actual cue change/expiry still flushes the layer and clears pages, including while paused/backpressured. Existing final checks and feedback publication are not weakened. Pause, close and renderer faults still clear raster state. The system layer may retain its own frame; this is not a guarantee of immediate total memory release.
- `RegionCaptureChannel.swift`: eliminate the duplicated first whole-text fit measurement; reuse deterministic prefix fit measurements inside a single pagination iteration (by grapheme count, not across pages/cues). No retained measurement cache, no change to wrapping, page limits, exact reconstruction, feedback or the existing conservative binary-search/fallback policy. The fit callback is assumed deterministic during a single call, as in production UIKit layout. No change to rendering cadence, timestamp, or native cancellation ownership.

## References (independent implementation)
- Apple: [Responding to low-memory warnings](https://developer.apple.com/documentation/xcode/responding-to-low-memory-warnings) — release recreatable caches without traversing unrelated state.
- Apple: [AVSampleBufferDisplayLayer flushAndRemoveImage](https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/flushandremoveimage%28%29) and [enqueue](https://developer.apple.com/documentation/avfoundation/avsamplebufferdisplaylayer/enqueue%28_%3A%29) — distinguish displayed-image removal from ordinary cached pixel eviction. No migration to new renderer APIs in this stage.

## Evidence
- 20,000 deterministic synthetic pagination comparisons against the frozen 12B splitter: identical results; 229337 -> 206354 fit calls (10.02% fewer), 9900 scenarios reduced. Includes monotone and nonmonotone fit predicates; this does not establish optimal splitting or native glyph measurement timing.
- 2,000 simulated pixel eviction lifecycles: weak references released, same cue/page/dwell retained, replacement and expired cue rejected, live raster recreation. Source integration assertions confirm authorization/flush/enqueue paths preserved.
- 12 historical PiP/region smoke groups: 11A, 11J, 11K, 11L, 11M, 11N, 11O, 11P, 11R, 9O, 9W, 9Z all pass. Stage 12A cache rerun on 12C passes (20,000 operations, 2529 byte evictions; compile 7.15s, run 32.32s). Portable project review passed (25 Swift syntax files, plist/project checks, 8 Swift Package tests). Thus 14 related historical groups including portable review and cache. No full history rerun in 12C. Previous 12B follow-up report included separately.
- No Xcode/iOS SDK compilation, native rendering, real API or device resource profiling performed; native behavior and actual CPU/memory improvements unverified.

Run `bash Tests/run-stage12c-smoke.sh`; `LB_REGRESSION_JOBS=3 bash Tests/run-stage12c-smoke.sh full /tmp/lb12c-history` also invokes 12B/12A and historical runner. For long tests, compile and execute separately with sufficient time allowance. See zipped raw logs and device checklist.
