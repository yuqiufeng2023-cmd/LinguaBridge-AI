# Build 110 Stage 11N source review

Baseline: full Stage 11M archive, all 464 recorded SHA-256 entries checked before editing. Production changes confined to RegionCaptureChannel.swift, RegionPiPPreview.swift and BroadcastOCR/SampleHandler.swift. All original paths preserved.

## Implementation
- In the existing experimental dynamic Latin-source/Chinese-target PiP mode, reuse the 11M measured page planner only if each page has CJK, no feedback marker, a bounded nonempty canonical key, and the original complete caption is preserved. Otherwise retain whole-cue adaptive layout. Existing foreground live capture remains whole-cue. Page dwell, maximum four pages and original 120-character upstream limit remain unchanged.
- The page plan is tied to the exact full caption (run, cue ID, source, translated text), and the renderer retains a single raster keyed to selected cue and page text. New cue, pause, failure, close and style changes follow the existing invalidation/authorization rules. Only a successfully enqueued real page advances dwell. A different page cannot authorize a different source. Before enqueue, recheck full cue, exact proposed page and active PiP authorization. Publish a salted SHA-256 lease for the actual page, never for a non-rendered overflow notice. The single atomic mailbox still replaces the previous digest, rather than storing arbitrary text or history.
- Dynamic OCR now checks the marker and exact currently leased digest before rejecting CJK or normalizing the source. This fixes an unreachable exact feedback check for recognized Chinese output. A matching overlay publishes a non-source state and clears stability. No fuzzy/substring filtering, no new API requests or OCR cycles, no new dependencies. Full recognized CJK is still excluded from source even when the previous page digest is replaced. A crop containing only Latin fragments, OCR misread of CJK, or an overlay missing both markers can still evade detection; do not claim a complete loop-prevention solution. Extra digest checks may incur a small cost, and repeated overlay detection can invoke the existing watchdog. Enqueue is not proof of actual presentation; display and mailbox updates are not atomic together. Existing diagnostic/startup, freshness, and playback-duration policies are unchanged.

## References
- Subtitle Edit split/rebalance lines: https://github.com/SubtitleEdit/subtitleedit/blob/main/docs/features/split-break-long-lines.md
- Apple Vision recognized text and top candidates: https://developer.apple.com/documentation/vision/vnrecognizedtext
Independent Swift implementation; no third-party source incorporated.

## Verification limits
Portable Swift harness uses 20,000 deterministic page-plan scenarios (3,521 multiple-page, 16,479 whole-page), 20,000 simulated raster cache hits, exact mock digest classification and actual local mailbox replacement/expiry/revoke with synthetic hex digests. UIKit layout, ReplayKit frame timing, actual CryptoKit digest generation on iOS, dynamic Apple/cloud requests, feedback in actual PiP and CPU/power remain unverified. Production Swift syntax parse is not iOS SDK typecheck or Xcode build. No GitHub upload.
