# Build 110 Stage 11M source review

Baseline: full Stage 11L ZIP. All 458 listed SHA-256 entries verified before modification. Only RegionCaptureChannel.swift, RegionPiPPreview.swift, README and new verification files changed. No source removed.

## Implementation
- One-shot, foreground-only translation preview after capture is stopped can split an authorized long caption if it does not fit at the selected readable target (min(32, effective font ceiling)). Use the existing UIKit measurement and body geometry for both planning and rendering. Prefer sentence punctuation, then phrase punctuation, then whitespace, then grapheme boundaries. Avoid preferential punctuation breaks between digits; hard breaks can still split a number/word. Preserve exact text concatenation, including whitespace, and do not split extended grapheme clusters. Bound planning to 120 characters, 4 KiB and four pages. If planning fails, use existing complete-text adaptive font/overflow notice instead. The original upstream 120-character truncation is NOT removed.
- Cache the page plan for the same text and effective font; do not rebuild it at every refresh. Keep only the existing single raster cache. Palette changes invalidate pixels but not the page sequence. Effective font changes replan from page one. Each page is held for an estimated 2.5–6 seconds, depending on grapheme count, starting only when a sample is enqueued (not proof of physical presentation). Advance at most one page per successful enqueue, never loop. Pause/render fault suspends dwell until next enqueue. Closing clears the plan. No additional timers, tasks, OCR requests, API requests, background privileges or playback-duration policy changes.
- Most importantly: the full original authorized string remains the pre-enqueue comparison; no page grants or extends authorization. Existing one-shot authorization still expires 20 seconds after creation or upon leaving foreground/capture restart. Not all pages are guaranteed to fit within remaining authorization. Dynamic and foreground live capture keep whole-cue rendering, two marker bands, feedback digest and existing revocation logic; partial-page feedback matching would require separate protocol work and real-device validation. No changes to BroadcastOCR, live cue gate or cloud driver.

## Public design reference
- Subtitle Edit split/rebalance long lines: https://github.com/SubtitleEdit/subtitleedit/blob/main/docs/features/split-break-long-lines.md
- Subtitle Edit logical punctuation splitting discussion: https://github.com/SubtitleEdit/subtitleedit/discussions/10115
Independent Swift implementation; no third-party source incorporated.

## Verification limits
Portable Swift harness tests 20,000 deterministic simulated capacity/timing scenarios (17,585 split plans, 2,415 fallbacks), exact concatenation, unicode, punctuation and timing. It does NOT measure UIKit text geometry, actual sample presentation, CPU/power, OCR feedback or real iPhone playback. Existing 11L/11K/11J/11A/9O/9W/9Z harnesses passed. Production Swift syntax parse only; no iOS SDK typecheck, Xcode build, real API, device test or GitHub upload.
